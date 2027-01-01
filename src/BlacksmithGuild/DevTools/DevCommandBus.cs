using BlacksmithGuild.CampaignRuntime;
using BlacksmithGuild.ClanIntel;
using BlacksmithGuild.Cohesion;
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
using BlacksmithGuild.DevTools.Assistive;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.Automation;
using BlacksmithGuild.DevTools.QuickStart;
using BlacksmithGuild.DevTools.Reporting;

namespace BlacksmithGuild.DevTools
{
    public enum DevCommandResult
    {
        Success,
        Blocked,
        Failed,
        Unknown
    }

    public static class DevCommandBus
    {
        public static DevCommandResult TryRun(
            string commandName,
            string source,
            string hotkeyLabel = null,
            int sequence = -1,
            AssistiveCommandInboxPayload payload = null)
        {
            GameSessionState.SyncForgeStatus();

            var commandId = !string.IsNullOrWhiteSpace(payload?.CommandId)
                ? payload.CommandId
                : System.Guid.NewGuid().ToString("N");
            EmitCommandEvent(AutomationRuntimeEventEmitter.CommandReceived, commandId, commandName, context: payload);

            DebugLogger.Test(
                $"Command received: {commandName} (source: {source})",
                showInGame: false
            );

            if (!string.IsNullOrEmpty(hotkeyLabel))
            {
                HotkeyTraceService.OnCommandReceived(hotkeyLabel, commandName);
            }

            var travelName = ExtractAutoTravelName(commandName);
            if (travelName != null)
            {
                commandName = AutoTravelService.AutoTravelPrefix + travelName;
            }

            if (travelName == null && !DevCommandRegistry.IsRegistered(commandName))
            {
                DebugLogger.Test($"Unknown command: {commandName}");
                ForgeStatus.RecordCommand(commandName, source, "FAIL", "unknown command", sequence);
                NotifyUnknown(commandName, hotkeyLabel);
                return DevCommandResult.Unknown;
            }

            NotifyRequest(commandName, hotkeyLabel);

            if (IsMutationCommand(commandName))
            {
                DebugLogger.Test($"MUTATION COMMAND: {commandName}", showInGame: false);
                DebugLogger.Test("Use disposable campaign only.", showInGame: false);
            }

            if (RequiresRiskyGate(commandName))
            {
                string riskyBlockReason;
                bool canRun;
                if (IsSettlementTradeCommand(commandName))
                {
                    canRun = GameReadinessService.CanRunSettlementTrade(out riskyBlockReason);
                }
                else if (commandName == TavernHeroRecruitmentService.RecruitTavernHeroVisibleNowCommand)
                {
                    canRun = GameReadinessService.CanRunTavernRecruitment(out riskyBlockReason);
                }
                else if (commandName == BlacksmithingStaminaLoopService.LoopCommand
                    || commandName == BlacksmithingStaminaLoopService.MeasureCommand
                    || commandName == CraftingOrderService.InspectCommand
                    || commandName == CraftingOrderService.CompleteDaggerOrderCommand
                    || commandName == CraftingOrderService.ResearchDaggerCommand
                    || commandName == LadderWeaponForgeService.RunCommand
                    || commandName == KingdomTradeCircuitService.RunCommand
                    || commandName == KingdomTradeCircuitService.DispatchCaravansCommand)
                {
                    canRun = GameReadinessService.CanRunBlacksmithingLoop(out riskyBlockReason);
                }
                else
                {
                    canRun = GameReadinessService.CanRunRiskyCommands(out riskyBlockReason);
                }

                if (!canRun)
                {
                    var blockReason = riskyBlockReason;
                    DebugLogger.Test($"{commandName} blocked: {blockReason}");
                    ForgeStatus.RecordCommand(commandName, source, "BLOCKED", blockReason, sequence);
                    ForgeStatus.SetTest(commandName, "BLOCKED", blockReason);
                    CertificationTracker.OnCommandResult(commandName, DevCommandResult.Blocked, blockReason);
                    Sprint002CertificationTracker.OnCommandResult(commandName, DevCommandResult.Blocked, blockReason);
                    NotifyBlocked(commandName, hotkeyLabel, blockReason);
                    TraceCommandResult(hotkeyLabel, commandName, DevCommandResult.Blocked, blockReason);
                    return DevCommandResult.Blocked;
                }

                if (GameReadinessService.Verdict == PreflightVerdict.Unknown ||
                    GameReadinessService.Verdict == PreflightVerdict.Warn)
                {
                    DebugLogger.Test(
                        $"Warning: preflight was {GameReadinessService.Verdict}; proceeding with {commandName}.",
                        showInGame: false
                    );
                }
            }

            DebugLogger.Test($"Command started: {commandName}", showInGame: false);
            RuntimeLifecycleWriter.RecordCommandStarted(commandName, sequence);
            EmitCommandEvent(AutomationRuntimeEventEmitter.CommandStarted, commandId, commandName, context: payload);

            if (commandName == PlayerKingdomService.FoundPlayerKingdomCommand
                || commandName == PlayerKingdomService.OperateAsKingdomCommand)
            {
                PlayerKingdomService.SetRequestSource(source);
            }

            var result = Execute(commandName, payload);
            EmitCommandEvent(
                result == DevCommandResult.Success
                    ? AutomationRuntimeEventEmitter.CommandCompleted
                    : AutomationRuntimeEventEmitter.CommandFailed,
                commandId,
                commandName,
                result,
                context: payload);
            ForgeStatus.RecordCommand(commandName, source, result.ToString(), null, sequence);
            CertificationTracker.OnCommandResult(commandName, result);
            Sprint002CertificationTracker.OnCommandResult(commandName, result);
            NotifyResult(commandName, hotkeyLabel, result);
            TraceCommandResult(hotkeyLabel, commandName, result);
            return result;
        }

        private static void TraceCommandResult(
            string hotkeyLabel,
            string commandName,
            DevCommandResult result,
            string reason = null)
        {
            if (string.IsNullOrEmpty(hotkeyLabel))
            {
                return;
            }

            var detail = reason ?? (result == DevCommandResult.Blocked
                ? GameReadinessService.LastBlockReason
                : null);
            HotkeyTraceService.OnCommandResult(hotkeyLabel, commandName, result, detail);
        }

        private static void NotifyRequest(string commandName, string hotkeyLabel)
        {
            if (string.IsNullOrEmpty(hotkeyLabel))
            {
                return;
            }

            switch (hotkeyLabel)
            {
                case "F9":
                    InGameNotice.Info(ModDisplay.CompactLine("F9", "Daily tick test requested."));
                    break;
                case "F11":
                    InGameNotice.Info(ModDisplay.CompactLine("F11", "Gold test requested."));
                    break;
                case "Ctrl+Alt+D":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+D", "Daily tick test requested."));
                    break;
                case "Ctrl+Alt+F":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+F", "Fast-forward toggle requested."));
                    break;
                case "Ctrl+Alt+S":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+S", "Progression test requested."));
                    break;
                case "Ctrl+Alt+X":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+X", "Smithing XP test requested."));
                    break;
                case "Ctrl+Alt+C":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+C", "Smithing focus test requested."));
                    break;
                case "Ctrl+Alt+B":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+B", "Abort movement automation requested."));
                    break;
                case "Ctrl+Alt+J":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+J", "Blacksmith stamina loop requested."));
                    break;
                case "Ctrl+Alt+K":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+K", "Blacksmith stamina loop abort requested."));
                    break;
                case "Ctrl+Alt+N":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+N", "Kingdom request: found or open the Kingdom screen."));
                    break;
                case "Ctrl+Alt+A":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+A", "Auto-garrison requested for all owned fiefs."));
                    break;
                case "Ctrl+Alt+E":
                    InGameNotice.Info(ModDisplay.CompactLine("Ctrl+Alt+E", "Start battle requested."));
                    break;
            }
        }

        private static void NotifyBlocked(string commandName, string hotkeyLabel, string blockReason)
        {
            if (!string.IsNullOrEmpty(hotkeyLabel))
            {
                InGameNotice.Blocked(ModDisplay.CompactLine(hotkeyLabel, $"BLOCKED: {blockReason}"));
                return;
            }

            InGameNotice.Blocked(ModDisplay.CompactLine("Command", $"{commandName} blocked because {blockReason}"));
        }

        private static void NotifyUnknown(string commandName, string hotkeyLabel)
        {
            if (!string.IsNullOrEmpty(hotkeyLabel))
            {
                InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, $"FAILED: unknown command {commandName}"));
            }
        }

        private static void NotifyResult(string commandName, string hotkeyLabel, DevCommandResult result)
        {
            if (result == DevCommandResult.Blocked || result == DevCommandResult.Unknown)
            {
                return;
            }

            if (commandName == DevCommandRegistry.ShowForgeStatusCommand ||
                commandName == DevCommandRegistry.ListScenariosCommand ||
                commandName == SettlementDefenseService.AutoGarrisonHotkeyCommand ||
                commandName == ForgeRecommendationService.RankForgeCandidatesCommand ||
                commandName == ForgeRecommendationService.ShowForgeCandidateSourceCommand ||
                commandName == ForgeRecommendationService.ShowForgeDoctrineCommand ||
                commandName == ForgeRecommendationService.ProbeForgeRecipesCommand ||
                commandName == SmithingAuditService.ProbeSmithingAuditCommand ||
                commandName == SmithingAuditService.ProbeSmithingRefineApiCommand ||
                commandName == CompanionSmithingQueueService.ShowQueueCommand ||
                commandName == FoodAdvisoryService.AnalyzeFoodCommand ||
                commandName == PartySpeedManagementService.AnalyzePartySpeedCommand ||
                commandName == PartySpeedManagementService.ShowPartySpeedPlanCommand ||
                commandName == TroopLevelingService.ShowCandidatesCommand ||
                commandName == MarketIntelligenceService.MarketSnapshotNowCommand ||
                commandName == HorseMarketRecommendationService.AnalyzeHorseMarketCommand ||
                commandName == HorseMarketRecommendationService.ShowHorseMarketIntelCommand ||
                commandName == HorseMarketRecommendationService.RankHorseMarketActionsCommand ||
                commandName == AutoTravelService.ShowAutoTravelChoicesCommand ||
                commandName == TavernHeroIntelService.AnalyzeTavernHeroesCommand ||
                commandName == TavernHeroIntelService.ShowTavernHeroIntelCommand ||
                commandName == TavernHeroRecruitmentProbeService.ProbeTavernRecruitmentApiCommand ||
                commandName == SettlementNavigationService.NavigateToSettlementTavernNowCommand ||
                commandName == CohesionEngine.AnalyzeCohesionOpportunitiesCommand ||
                commandName == CohesionEngine.ShowCohesionPlanCommand ||
                commandName == MapTradeRouteSafetyAnalyzer.AnalyzeMapTradeRouteSafetyCommand ||
                commandName == MapTradeAutonomousService.ShowMapTradeRouteStatusCommand ||
                commandName == MapTradeAutonomousService.AnalyzeTacticalConvergenceCommand ||
                commandName == MapTradeAutonomousService.ShowTacticalConvergenceCommand ||
                commandName == CampaignRuntimeGovernor.RunCampaignGovernorCycleNowCommand ||
                commandName == CampaignRuntimeGovernor.ShowCampaignGovernorDecisionCommand ||
                commandName == CampaignRuntimeGovernor.PauseCampaignGovernorAutomationCommand ||
                commandName == CampaignRuntimeGovernor.ResumeCampaignGovernorAutomationCommand ||
                commandName == SaveIdentityReportService.ReportSaveIdentityNowCommand ||
                commandName == EngineToggleAuthority.ShowEngineToggleStateCommand ||
                commandName == EngineToggleAuthority.CycleEngineToggleModeCommand ||
                commandName == EngineToggleAuthority.SetEngineToggleManualCommand ||
                commandName == EngineToggleAuthority.SetEngineToggleHybridCommand ||
                commandName == EngineToggleAuthority.SetEngineToggleAutomationCommand ||
                commandName == CampaignRuntimeRegent.ShowRuntimeRegentStateCommand ||
                commandName == CampaignRouteCouncil.ConveneRouteCouncilCommand ||
                commandName == CampaignRouteCouncil.ShowRouteCouncilCommand ||
                commandName == HorseMarketAtlasService.ScanHorseAtlasCommand ||
                commandName == HorseMarketAtlasService.ShowHorseAtlasCommand ||
                commandName == HorseMarketAtlasService.RankHorseDestinationsCommand ||
                commandName == HerdLedgerService.AnalyzeHerdLedgerCommand ||
                commandName == HerdLedgerService.ShowHerdLedgerCommand ||
                commandName == MapTradeVanillaTradeDriver.ProbeVanillaTradeExecutionNowCommand ||
                commandName == ClanContextService.AnalyzeClanContextCommand ||
                commandName == ClanContextService.ShowClanContextCommand ||
                commandName == NobleNetworkService.AnalyzeNobleNetworkCommand ||
                commandName == NobleNetworkService.ShowNobleNetworkCommand ||
                commandName == MarriageCandidateService.AnalyzeMarriageCandidatesCommand ||
                commandName == CourtshipPlanService.ShowCourtshipPlanCommand ||
                commandName == ClanRoleBoardService.AnalyzeClanRolesCommand ||
                commandName == CourtshipProbeService.ProbeCourtshipApiCommand ||
                commandName == AssistiveTownToTownProbeService.Command ||
                commandName == AssistiveLeaveTownTravelService.Command ||
                commandName == CraftingOrderService.InspectCommand ||
                commandName == MapTradeForgeHandoffService.RunForgeHandoffAfterTradeNowCommand ||
                IsTavernDoctrineCommand(commandName) ||
                IsAutoCharacterBuildNonMutationCommand(commandName))
            {
                return;
            }

            if (!string.IsNullOrEmpty(hotkeyLabel))
            {
                NotifyHotkeyResult(commandName, hotkeyLabel, result);
                return;
            }

            NotifyNonHotkeyResult(commandName, result);
        }

        private static void NotifyNonHotkeyResult(string commandName, DevCommandResult result)
        {
            if (result == DevCommandResult.Failed)
            {
                InGameNotice.Fail(ModDisplay.CompactLine("Command", $"{commandName} — {GetFailReason(commandName)}"));
                return;
            }

            if (result != DevCommandResult.Success)
            {
                return;
            }

            switch (commandName)
            {
                case DevCommandRegistry.AdvanceOneDayCommand:
                    InGameNotice.Success("DailyTick fired.");
                    break;
                case DevCommandRegistry.ToggleFastForwardCommand:
                    InGameNotice.Success(
                        TimeDevTools.IsFastForwardActive
                            ? "Fast-forward ON."
                            : "Fast-forward OFF."
                    );
                    break;
                case TreasuryDeltaWatchService.TreasurySnapshotNowCommand:
                    InGameNotice.Success(
                        $"Treasury snapshot gen={TreasuryDeltaWatchService.Summary.SnapshotGeneration}, actors={TreasuryDeltaWatchService.Summary.ActorsTracked}."
                    );
                    break;
                case WorkshopProfitWatchService.SnapshotNowCommand:
                    InGameNotice.Success(
                        $"Workshop watch gen={WorkshopProfitWatchService.Generation}, observations={WorkshopProfitWatchService.ObservationCount}."
                    );
                    break;
                case Market.GoodsPriceWatchService.SnapshotNowCommand:
                    InGameNotice.Success(
                        $"Goods price watch gen={Market.GoodsPriceWatchService.Generation}, observations={Market.GoodsPriceWatchService.ObservationCount}."
                    );
                    break;
                case EconomyTestScenarios.RichPlayerEconomyTestName:
                    InGameNotice.Success(
                        $"Gold test PASS, +{EconomyTestScenarios.RichPlayerGoldDelta}."
                    );
                    break;
                case EconomyTestScenarios.RestoreHeroGoldCommand:
                    InGameNotice.Success(ModDisplay.CompactLine("Gold", "restored to 20,000,000."));
                    break;
                case PlayerKingdomService.FoundPlayerKingdomCommand:
                    InGameNotice.Success(ModDisplay.CompactLine("Kingdom", PlayerKingdomService.LastSummary ?? "Kingdom ready."));
                    break;
                default:
                    DebugLogger.Test($"{commandName} succeeded (file/inbox source).", showInGame: false);
                    break;
            }
        }

        private static void NotifyHotkeyResult(string commandName, string hotkeyLabel, DevCommandResult result)
        {
            switch (hotkeyLabel)
            {
                case "F9":
                case "Ctrl+Alt+D":
                    if (result == DevCommandResult.Success)
                    {
                        InGameNotice.Success(
                            hotkeyLabel == "F9"
                                ? ModDisplay.CompactLine("F9", "DailyTick fired.")
                                : ModDisplay.CompactLine("Ctrl+Alt+D", "DailyTick fired.")
                        );
                    }
                    else
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, $"FAILED: {GetFailReason(commandName)}"));
                    }
                    break;

                case "F10":
                case "Ctrl+Alt+F":
                    if (result == DevCommandResult.Success)
                    {
                        var onOff = TimeDevTools.IsFastForwardActive ? "ON." : "OFF.";
                        InGameNotice.Success(ModDisplay.CompactLine(hotkeyLabel, $"Fast-forward {onOff}"));
                    }
                    else
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, $"FAILED: {GetFailReason(commandName)}"));
                    }
                    break;

                case "F11":
                    if (result == DevCommandResult.Success)
                    {
                        InGameNotice.Success(
                            ModDisplay.CompactLine(
                                "F11",
                                $"Gold test PASS, +{EconomyTestScenarios.RichPlayerGoldDelta}.")
                        );
                    }
                    else
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine("F11", $"FAILED: {GetFailReason(commandName)}"));
                    }
                    break;

                case "Ctrl+Alt+B":
                    if (result == DevCommandResult.Blocked || result == DevCommandResult.Failed)
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, $"FAILED: {GetFailReason(commandName)}"));
                    }

                    break;

                case "Ctrl+Alt+P":
                    if (result == DevCommandResult.Success)
                    {
                        InGameNotice.Success(ModDisplay.CompactLine(hotkeyLabel, "Point/skill grant applied. Check the receipt."));
                    }
                    else
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, "FAILED: point/skill grant. Check BlacksmithGuild_PointsGrant.json."));
                    }
                    break;

                case "Ctrl+Alt+H":
                    if (result == DevCommandResult.Success)
                    {
                        InGameNotice.Success(ModDisplay.CompactLine(hotkeyLabel, "Trainer levers applied. Check the receipt."));
                    }
                    else
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, $"FAILED: trainer levers. Check BlacksmithGuild_Trainer.json."));
                    }
                    break;

                case "Ctrl+Alt+N":
                    if (result == DevCommandResult.Success)
                    {
                        InGameNotice.Success(ModDisplay.CompactLine(hotkeyLabel, PlayerKingdomService.LastSummary ?? "Kingdom ready."));
                    }
                    else
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, $"FAILED: {GetFailReason(commandName)}"));
                    }
                    break;

                default:
                    if (result == DevCommandResult.Success)
                    {
                        InGameNotice.Success(ModDisplay.CompactLine(hotkeyLabel, $"{commandName} completed."));
                    }
                    else if (result == DevCommandResult.Failed)
                    {
                        InGameNotice.Fail(ModDisplay.CompactLine(hotkeyLabel, $"FAILED: {GetFailReason(commandName)}"));
                    }
                    break;
            }
        }

        private static string GetFailReason(string commandName)
        {
            if (commandName == DevCommandRegistry.AdvanceOneDayCommand ||
                commandName == DevCommandRegistry.ToggleFastForwardCommand)
            {
                return TimeDevTools.LastFailReason ?? "command failed";
            }

            if (commandName == EconomyTestScenarios.RichPlayerEconomyTestName)
            {
                return EconomyTestScenarios.LastFailReason ?? "command failed";
            }

            if (commandName == EconomyTestScenarios.RestoreHeroGoldCommand)
            {
                return EconomyTestScenarios.LastFailReason ?? "hero gold restore failed";
            }

            if (commandName == PlayerKingdomService.FoundPlayerKingdomCommand ||
                commandName == PlayerKingdomService.OperateAsKingdomCommand)
            {
                return PlayerKingdomService.LastFailReason ?? "kingdom command failed";
            }

            if (commandName != null && commandName.StartsWith(AutoTravelService.AutoTravelPrefix))
            {
                return AutoTravelService.LastFailReason ?? "auto-travel failed";
            }

            if (commandName == AutoTravelService.ShowAutoTravelChoicesCommand ||
                commandName == AutoTravelService.AutoTravelToRecommendedCommand ||
                commandName == AutoTravelService.AutoTravelChoice1Command ||
                commandName == AutoTravelService.AutoTravelChoice2Command ||
                commandName == AutoTravelService.AutoTravelChoice3Command ||
                commandName == AutoTravelService.AutoTravelChoice4Command ||
                commandName == AutoTravelService.AutoTravelChoice5Command)
            {
                return AutoTravelService.LastFailReason ?? "auto-travel failed";
            }

            if (commandName == FoodAdvisoryService.AnalyzeFoodCommand)
            {
                return FoodAdvisoryService.LastFailReason ?? "food advisory failed";
            }

            if (commandName == PartySpeedManagementService.AnalyzePartySpeedCommand ||
                commandName == PartySpeedManagementService.ShowPartySpeedPlanCommand)
            {
                return PartySpeedManagementService.LastFailReason ?? "party speed plan failed";
            }

            if (commandName == NativeConsoleTransportService.RunCommand)
            {
                return NativeConsoleTransportService.LastFailReason
                       ?? NativeConsoleTransportService.LastBlockedReason
                       ?? "hidden native console transport failed";
            }

            if (commandName == TroopLevelingService.LevelTroopNowCommand ||
                commandName == TroopLevelingService.ShowCandidatesCommand)
            {
                return TroopLevelingService.LastFailReason ?? "troop leveling failed";
            }

            if (commandName == CompanionSmithingQueueService.SyncQueueCommand ||
                commandName == CompanionSmithingQueueService.ShowQueueCommand)
            {
                return CompanionSmithingQueueService.LastFailReason ?? "companion smithing queue failed";
            }

            if (commandName == TavernHeroRecruitmentService.RecruitTavernHeroVisibleNowCommand)
            {
                return TavernHeroRecruitmentService.LastFailReason
                       ?? TavernHeroRecruitmentService.LastBlockedReason
                       ?? "tavern recruitment failed";
            }

            if (commandName == TavernHeroIntelService.AnalyzeTavernHeroesCommand
                || commandName == TavernHeroIntelService.ShowTavernHeroIntelCommand
                || commandName == SettlementNavigationService.NavigateToSettlementTavernNowCommand)
            {
                return "tavern command failed";
            }

            if (commandName == CohesionExecutionDriver.RunVisibleCohesionMoveNowCommand)
            {
                return CohesionExecutionDriver.LastFailReason ?? "cohesion move failed";
            }

            if (commandName == MapTradeAutonomousService.RunAutonomousVisibleTradeRouteNowCommand)
            {
                return MapTradeAutonomousService.LastFailReason ?? "map trade route failed";
            }

            if (commandName == AutonomousGuildLoopService.RunAutonomousGuildLoopNowCommand)
            {
                return AutonomousGuildLoopService.LastFailReason ?? "autonomous guild loop failed";
            }

            if (commandName == AssistiveTownToTownProbeService.Command)
            {
                return AssistiveTownToTownProbeService.LastFailReason ?? "assistive town-trade probe failed";
            }

            if (commandName == DevSaveService.SaveDevStartSaveNowCommand)
            {
                return DevSaveService.LastFailReason ?? "dev save failed";
            }

            if (commandName == ReloadSaveService.PrepareReloadCloseNowCommand)
            {
                return ReloadSaveService.LastFailReason ?? "reload save/close failed";
            }

            if (commandName == BlacksmithingStaminaLoopService.LoopCommand
                || commandName == BlacksmithingStaminaLoopService.AbortLoopCommand
                || commandName == BlacksmithingStaminaLoopService.MeasureCommand)
            {
                return BlacksmithingStaminaLoopService.LastFailReason ?? "stamina loop command failed";
            }

            if (commandName == CraftingOrderService.InspectCommand
                || commandName == CraftingOrderService.CompleteDaggerOrderCommand
                || commandName == CraftingOrderService.ResearchDaggerCommand)
            {
                return CraftingOrderService.LastFailReason ?? "crafting order command failed";
            }

            if (commandName == LadderWeaponForgeService.RunCommand)
            {
                return LadderWeaponForgeService.LastFailReason ?? "named ladder forge failed";
            }

            if (commandName == KingdomTradeCircuitService.RunCommand
                || commandName == KingdomTradeCircuitService.DispatchCaravansCommand)
            {
                return KingdomTradeCircuitService.LastFailReason ?? "kingdom trade circuit failed";
            }

            if (commandName == CampaignRuntimeGovernor.RunCampaignGovernorCycleNowCommand ||
                commandName == CampaignRuntimeGovernor.ShowCampaignGovernorDecisionCommand ||
                commandName == CampaignRuntimeGovernor.PauseCampaignGovernorAutomationCommand ||
                commandName == CampaignRuntimeGovernor.ResumeCampaignGovernorAutomationCommand)
            {
                return "campaign governor command failed";
            }
            if (commandName == AssistiveLeaveTownTravelService.Command)
            {
                return AssistiveLeaveTownTravelService.LastFailReason ?? "assistive leave-town travel failed";
            }

            if (commandName == AutoCharacterBuild.HeroArmorConfigurationService.ApplyCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.AutoOnCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.AutoOffCommand)
            {
                return AutoCharacterBuild.HeroArmorConfigurationService.LastFailReason ?? "hero armor command failed";
            }

            if (commandName == AutoCharacterBuild.CompanionProgressionParityService.ApplyCommand)
            {
                return AutoCharacterBuild.CompanionProgressionParityService.LastFailReason ?? "companion progression parity failed";
            }

            if (commandName == DynastySpawnService.SpawnCommand || commandName == DynastySpawnService.SpawnFamilyCommand)
            {
                return DynastySpawnService.LastFailReason ?? "dynasty spawn failed";
            }

            if (commandName == ClanPatrol.ClanPatrolService.SpawnCommand)
            {
                return ClanPatrol.ClanPatrolService.LastFailReason ?? "clan patrol failed";
            }

            if (commandName == ClanPatrol.FriendlyClanService.CreateCommand)
            {
                return ClanPatrol.FriendlyClanService.LastFailReason ?? "friendly clan failed";
            }

            return "command failed";
        }

        private static bool IsSettlementTradeCommand(string commandName)
        {
            return commandName == MapTradeVanillaTradeDriver.ProbeVanillaTradeExecutionNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbePackAnimalBuyNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbeFoodBuyNowCommand;
        }

        private static bool RequiresRiskyGate(string commandName)
        {
            return commandName == DevCommandRegistry.AdvanceOneDayCommand
                || commandName == DevCommandRegistry.ToggleFastForwardCommand
                || commandName == EconomyTestScenarios.RichPlayerEconomyTestName
                || commandName == PlayerKingdomService.FoundPlayerKingdomCommand
                || commandName == PlayerKingdomService.OperateAsKingdomCommand
                || commandName == CharacterProgressionTestScenarios.RichSmithingProgressionTestName
                || commandName == CharacterProgressionTestScenarios.AddSmithingXpCommand
                || commandName == CharacterProgressionTestScenarios.AddSmithingFocusCommand
                || commandName == CharacterProgressionTestScenarios.AddEnduranceAttributeCommand
                || commandName == CharacterProgressionTestScenarios.GrantProgressionPointsCommand
                || commandName == AutoCharacterBuildService.ApplyAutoCharacterBuildCommand
                || commandName == AutoCharacterBuild.HeroGeneralConfigurationService.ApplyCommand
                || commandName == AutoCharacterBuild.CompanionProgressionParityService.ApplyCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.ApplyCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.AutoOnCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.AutoOffCommand
                || commandName == DynastySpawnService.SpawnCommand
                || commandName == DynastySpawnService.SpawnFamilyCommand
                || commandName == ClanPatrol.ClanPatrolService.SpawnCommand
                || commandName == ClanPatrol.FriendlyClanService.CreateCommand
                || commandName == DevSaveService.SaveDevStartSaveNowCommand
                || commandName == AutoTravelService.AutoTravelToRecommendedCommand
                || commandName == AutoTravelService.AutoTravelChoice1Command
                || commandName == AutoTravelService.AutoTravelChoice2Command
                || commandName == AutoTravelService.AutoTravelChoice3Command
                || commandName == AutoTravelService.AutoTravelChoice4Command
                || commandName == AutoTravelService.AutoTravelChoice5Command
                || (commandName != null && commandName.StartsWith(AutoTravelService.AutoTravelPrefix))
                || commandName == TavernHeroRecruitmentService.RecruitTavernHeroVisibleNowCommand
                || commandName == CohesionExecutionDriver.RunVisibleCohesionMoveNowCommand
                || commandName == MapTradeAutonomousService.RunAutonomousVisibleTradeRouteNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbeVanillaTradeExecutionNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbePackAnimalBuyNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbeFoodBuyNowCommand
                || commandName == SmithingSmeltService.RunWeaponSmeltNowCommand
                || commandName == BlacksmithingService.RunCommand
                || commandName == BlacksmithingStaminaLoopService.LoopCommand
                || commandName == BlacksmithingStaminaLoopService.MeasureCommand
                || commandName == CraftingOrderService.CompleteDaggerOrderCommand
                || commandName == CraftingOrderService.ResearchDaggerCommand
                || commandName == LadderWeaponForgeService.RunCommand
                || commandName == KingdomTradeCircuitService.RunCommand
                || commandName == KingdomTradeCircuitService.DispatchCaravansCommand
                || commandName == AutonomousGuildLoopService.RunAutonomousGuildLoopNowCommand;
        }

        private static bool IsMutationCommand(string commandName)
        {
            return commandName == EconomyTestScenarios.RichPlayerEconomyTestName
                || commandName == PlayerKingdomService.FoundPlayerKingdomCommand
                || commandName == PlayerKingdomService.OperateAsKingdomCommand
                || commandName == CharacterProgressionTestScenarios.RichSmithingProgressionTestName
                || commandName == CharacterProgressionTestScenarios.AddSmithingXpCommand
                || commandName == CharacterProgressionTestScenarios.AddSmithingFocusCommand
                || commandName == CharacterProgressionTestScenarios.AddEnduranceAttributeCommand
                || commandName == CharacterProgressionTestScenarios.GrantProgressionPointsCommand
                || commandName == NativeConsoleTransportService.RunCommand
                || commandName == SettlementDefenseService.AutoGarrisonHotkeyCommand
                || commandName == BattleStartService.StartBattleHotkeyCommand
                || commandName == TrainerModelService.ApplyCommand
                || commandName == TroopLevelingService.LevelTroopNowCommand
                || commandName == HeroNamingService.ApplyCommand
                || commandName == AutoCharacterBuildService.ApplyAutoCharacterBuildCommand
                || commandName == AutoCharacterBuild.HeroGeneralConfigurationService.ApplyCommand
                || commandName == AutoCharacterBuild.CompanionProgressionParityService.ApplyCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.ApplyCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.AutoOnCommand
                || commandName == AutoCharacterBuild.HeroArmorConfigurationService.AutoOffCommand
                || commandName == DynastySpawnService.SpawnCommand
                || commandName == DynastySpawnService.SpawnFamilyCommand
                || commandName == ClanPatrol.ClanPatrolService.SpawnCommand
                || commandName == ClanPatrol.FriendlyClanService.CreateCommand
                || commandName == DevSaveService.SaveDevStartSaveNowCommand
                || commandName == SmithingSafeActionService.RunSmithingSafeActionNowCommand
                || commandName == CompanionSmithingQueueService.SyncQueueCommand
                || commandName == AutoTravelService.AutoTravelToRecommendedCommand
                || commandName == AutoTravelService.AutoTravelChoice1Command
                || commandName == AutoTravelService.AutoTravelChoice2Command
                || commandName == AutoTravelService.AutoTravelChoice3Command
                || commandName == AutoTravelService.AutoTravelChoice4Command
                || commandName == AutoTravelService.AutoTravelChoice5Command
                || (commandName != null && commandName.StartsWith(AutoTravelService.AutoTravelPrefix))
                || commandName == TavernHeroRecruitmentService.RecruitTavernHeroVisibleNowCommand
                || commandName == CohesionExecutionDriver.RunVisibleCohesionMoveNowCommand
                || commandName == MapTradeAutonomousService.RunAutonomousVisibleTradeRouteNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbeVanillaTradeExecutionNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbePackAnimalBuyNowCommand
                || commandName == MapTradeVanillaTradeDriver.ProbeFoodBuyNowCommand
                || commandName == SmithingSmeltService.RunWeaponSmeltNowCommand
                || commandName == BlacksmithingService.RunCommand
                || commandName == BlacksmithingStaminaLoopService.LoopCommand
                || commandName == BlacksmithingStaminaLoopService.MeasureCommand
                || commandName == CraftingOrderService.CompleteDaggerOrderCommand
                || commandName == CraftingOrderService.ResearchDaggerCommand
                || commandName == LadderWeaponForgeService.RunCommand
                || commandName == KingdomTradeCircuitService.RunCommand
                || commandName == KingdomTradeCircuitService.DispatchCaravansCommand
                || commandName == AutonomousGuildLoopService.RunAutonomousGuildLoopNowCommand;
        }

        private static DevCommandResult Execute(string commandName, AssistiveCommandInboxPayload payload = null)
        {
            switch (commandName)
            {
                case DevCommandRegistry.ListScenariosCommand:
                    ListRegisteredCommands();
                    return DevCommandResult.Success;
                case DevCommandRegistry.ShowForgeStatusCommand:
                    ForgeStatus.DisplaySummaryInGame();
                    return DevCommandResult.Success;
                case DevCommandRegistry.AdvanceOneDayCommand:
                    return TimeDevTools.AdvanceOneDay() ? DevCommandResult.Success : DevCommandResult.Failed;
                case DevCommandRegistry.ToggleFastForwardCommand:
                    return TimeDevTools.ToggleFastForward() ? DevCommandResult.Success : DevCommandResult.Failed;
                case DevCommandRegistry.ResumeCampaignClockCommand:
                    return TimeDevTools.ResumeCampaignClock() ? DevCommandResult.Success : DevCommandResult.Failed;
                case EconomyTestScenarios.RichPlayerEconomyTestName:
                    return EconomyTestScenarios.RunRichPlayerEconomyTest();
                case EconomyTestScenarios.RestoreHeroGoldCommand:
                    return EconomyTestScenarios.RunRestoreHeroGold();
                case PlayerKingdomService.FoundPlayerKingdomCommand:
                    return PlayerKingdomService.FoundPlayerKingdom();
                case PlayerKingdomService.OperateAsKingdomCommand:
                    return PlayerKingdomService.OperateAsKingdom();
                case CharacterProgressionTestScenarios.RichSmithingProgressionTestName:
                    return CharacterProgressionTestScenarios.RunRichSmithingProgressionTest();
                case CharacterProgressionTestScenarios.AddSmithingXpCommand:
                    return CharacterProgressionTestScenarios.RunAddSmithingXpOnly();
                case CharacterProgressionTestScenarios.AddSmithingFocusCommand:
                    return CharacterProgressionTestScenarios.RunAddSmithingFocusOnly();
                case CharacterProgressionTestScenarios.AddEnduranceAttributeCommand:
                    return CharacterProgressionTestScenarios.RunAddEnduranceAttributeOnly();
                case CharacterProgressionTestScenarios.GrantProgressionPointsCommand:
                    return CharacterProgressionTestScenarios.RunGrantProgressionPoints();
                case NativeConsoleTransportService.RunCommand:
                    return NativeConsoleTransportService.RunNativeConsoleCommands();
                case SettlementDefenseService.AutoGarrisonHotkeyCommand:
                    return SettlementDefenseService.AutoGarrisonOwnedFiefs();
                case BattleStartService.StartBattleHotkeyCommand:
                    return BattleStartService.StartBattleNow();
                case TrainerModelService.ApplyCommand:
                    return TrainerModelService.ApplyTrainerLevers();
                case TrainerModelService.ShowCommand:
                    return TrainerModelService.ShowTrainerLevers();
                case TroopLevelingService.LevelTroopNowCommand:
                    return TroopLevelingService.LevelTroopNow();
                case TroopLevelingService.ShowCandidatesCommand:
                    return TroopLevelingService.ShowTroopLevelingCandidates();
                case HeroNamingService.ApplyCommand:
                    return HeroNamingService.ApplyHeroNaming();
                case HeroNamingService.ShowCommand:
                    return HeroNamingService.ShowHeroNaming();
                case TreasuryDeltaWatchService.TreasurySnapshotNowCommand:
                    return TreasuryDeltaWatchService.RunSnapshotNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case WorkshopProfitWatchService.SnapshotNowCommand:
                    return WorkshopProfitWatchService.RunSnapshotNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case Market.GoodsPriceWatchService.SnapshotNowCommand:
                    return Market.GoodsPriceWatchService.RunSnapshotNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.RankForgeCandidatesCommand:
                    return ForgeRecommendationService.RunRankNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.SetForgeCandidateSourceStubCommand:
                    return ForgeRecommendationService.SetRequestedSourceKind(ForgeCandidateSourceKind.Stub)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.SetForgeCandidateSourceRealCommand:
                    return ForgeRecommendationService.SetRequestedSourceKind(ForgeCandidateSourceKind.Real)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.ShowForgeCandidateSourceCommand:
                    return ForgeRecommendationService.ShowCandidateSource()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.SetForgeDoctrineProfitForgeCommand:
                    return ForgeRecommendationService.SetActiveDoctrine(ForgeDoctrine.ProfitForge)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.SetForgeDoctrineRareMetalConservationCommand:
                    return ForgeRecommendationService.SetActiveDoctrine(ForgeDoctrine.RareMetalConservation)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.SetForgeDoctrineCashCrisisCommand:
                    return ForgeRecommendationService.SetActiveDoctrine(ForgeDoctrine.CashCrisis)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.ShowForgeDoctrineCommand:
                    return ForgeRecommendationService.ShowDoctrine()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ForgeRecommendationService.ProbeForgeRecipesCommand:
                    return ForgeRecipeProbeService.RunProbeNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SmithingAuditService.ProbeSmithingAuditCommand:
                    return SmithingAuditService.RunAuditNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SmithingAuditService.ProbeSmithingRefineApiCommand:
                    return SmithingAuditService.RunRefineApiProbeNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AutoCharacterBuildService.ApplyAutoCharacterBuildCommand:
                    return AutoCharacterBuildService.TryApplyFromCommand();
                case AutoCharacterBuild.HeroGeneralConfigurationService.GenerateCommand:
                    return AutoCharacterBuild.HeroGeneralConfigurationService.GenerateAll();
                case AutoCharacterBuild.HeroGeneralConfigurationService.ApplyCommand:
                    return AutoCharacterBuild.HeroGeneralConfigurationService.TryApplyFromCommand();
                case AutoCharacterBuild.CompanionProgressionParityService.ApplyCommand:
                    return AutoCharacterBuild.CompanionProgressionParityService.TryApplyFromCommand();
                case AutoCharacterBuild.HeroArmorConfigurationService.ApplyCommand:
                    return AutoCharacterBuild.HeroArmorConfigurationService.ApplyMainHeroArmor(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AutoCharacterBuild.HeroArmorConfigurationService.AutoOnCommand:
                    return AutoCharacterBuild.HeroArmorConfigurationService.EnableAutoApply(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AutoCharacterBuild.HeroArmorConfigurationService.AutoOffCommand:
                    return AutoCharacterBuild.HeroArmorConfigurationService.DisableAutoApply(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case DynastySpawnService.SpawnCommand:
                    return DynastySpawnService.TryRunInboxCommand(source: commandName, out _)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case DynastySpawnService.SpawnFamilyCommand:
                    return DynastySpawnService.TryRunInboxFamilyCommand(source: commandName, out _)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ClanPatrol.ClanPatrolService.SpawnCommand:
                    return ClanPatrol.ClanPatrolService.TryRunInboxCommand(source: commandName, out _)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ClanPatrol.FriendlyClanService.CreateCommand:
                    return ClanPatrol.FriendlyClanService.TryRunInboxCommand(source: commandName, out _)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case DevSaveService.SaveDevStartSaveNowCommand:
                    return DevSaveService.SaveDevStartNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AutoCharacterBuildService.ShowAutoCharacterBuildProfilesCommand:
                    return AutoCharacterBuildService.ShowProfiles();
                case AutoCharacterBuildService.ShowAutoCharacterBuildProfileCommand:
                    return AutoCharacterBuildService.ShowSelectedProfile();
                case AutoCharacterBuildService.SetAutoCharacterBuildForgeQuartermasterWarlordCommand:
                    return AutoCharacterBuildService.SetSelectedProfileById(AutoCharacterBuildProfileRegistry.DefaultProfileId);
                case AutoCharacterBuildService.SetAutoCharacterBuildSmithEconomistCommand:
                    return AutoCharacterBuildService.SetSelectedProfileById("SmithEconomist");
                case AutoCharacterBuildService.SetAutoCharacterBuildKingdomFounderCommand:
                    return AutoCharacterBuildService.SetSelectedProfileById("KingdomFounder");
                case AutoCharacterBuildService.SetAutoCharacterBuildStewardSurgeonEngineerCommand:
                    return AutoCharacterBuildService.SetSelectedProfileById("StewardSurgeonEngineer");
                case AutoCharacterBuildService.SetAutoCharacterBuildWarCaptainCommand:
                    return AutoCharacterBuildService.SetSelectedProfileById("WarCaptain");
                case AutoCharacterBuildService.SetAutoCharacterBuildLightTouchVanillaPlusCommand:
                    return AutoCharacterBuildService.SetSelectedProfileById("LightTouchVanillaPlus");
                case AutoCharacterBuildService.SetAutoCharacterBuildShadowTraderCommand:
                    return AutoCharacterBuildService.SetSelectedProfileById("ShadowTrader");
                case MarketIntelligenceService.MarketSnapshotNowCommand:
                    return MarketIntelligenceService.RunScanNow(MarketIntelligenceService.MarketSnapshotNowCommand)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case FoodAdvisoryService.AnalyzeFoodCommand:
                    return FoodAdvisoryService.RunAnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case HorseMarketRecommendationService.AnalyzeHorseMarketCommand:
                case HorseMarketRecommendationService.RankHorseMarketActionsCommand:
                    return HorseMarketRecommendationService.RunAnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case HorseMarketRecommendationService.ShowHorseMarketIntelCommand:
                    return HorseMarketRecommendationService.ShowLastIntel()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SmithingAdvisoryService.RunSmithingAdvisoryNowCommand:
                    return SmithingAdvisoryService.RunAdvisoryNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CompanionSmithingQueueService.SyncQueueCommand:
                    return CompanionSmithingQueueService.SyncQueueNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CompanionSmithingQueueService.ShowQueueCommand:
                    return CompanionSmithingQueueService.ShowQueueNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SmithingSafeActionService.RunSmithingSafeActionNowCommand:
                    if (SmithingSafeActionService.RunSafeActionNow(source: commandName))
                    {
                        return DevCommandResult.Success;
                    }

                    return SmithingSafeActionService.LastWasGuardrailBlock
                        ? DevCommandResult.Blocked
                        : DevCommandResult.Failed;
                case GuildLoopService.RunGuildLoopNowCommand:
                    return GuildLoopService.RunGuildLoopNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SmithingRestPlanService.RunSmithingRestPlanNowCommand:
                    return SmithingRestPlanService.RunRestPlanNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case BlacksmithAutomationService.RunBlacksmithAutomationNowCommand:
                    if (BlacksmithAutomationService.RunAutomationNow(source: commandName))
                    {
                        return DevCommandResult.Success;
                    }

                    return BlacksmithAutomationService.LastWasGuardrailBlock
                        ? DevCommandResult.Blocked
                        : DevCommandResult.Failed;
                case BlacksmithingService.PlanCommand:
                    return BlacksmithingService.PlanNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case BlacksmithingService.RunCommand:
                    return BlacksmithingService.RunNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case BlacksmithingStaminaLoopService.LoopCommand:
                    return BlacksmithingStaminaLoopService.StartLoopNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case BlacksmithingStaminaLoopService.AbortLoopCommand:
                    return BlacksmithingStaminaLoopService.AbortNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case BlacksmithingStaminaLoopService.MeasureCommand:
                    return BlacksmithingStaminaLoopService.StartProbeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case CraftingOrderService.InspectCommand:
                    return CraftingOrderService.InspectNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case CraftingOrderService.CompleteDaggerOrderCommand:
                    return CraftingOrderService.CompleteDaggerOrderNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case CraftingOrderService.ResearchDaggerCommand:
                    return CraftingOrderService.ResearchDaggerPartsNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case LadderWeaponForgeService.RunCommand:
                    return LadderWeaponForgeService.RunNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case KingdomTradeCircuitService.RunCommand:
                    return KingdomTradeCircuitService.RunNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case KingdomTradeCircuitService.DispatchCaravansCommand:
                    return KingdomTradeCircuitService.DispatchCaravansCommandRun(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case CharacterDoctrineService.ShowCharacterDoctrineCommand:
                    return CharacterDoctrineService.ShowDoctrineNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CharacterBuildVariantService.BuildCharacterChoiceCatalogNowCommand:
                    return CharacterBuildVariantService.BuildCatalogNow();
                case CharacterBuildVariantService.GenerateCharacterBuildCandidatesNowCommand:
                    return CharacterBuildVariantService.GenerateCandidatesNow();
                case CharacterBuildVariantService.SelectCharacterBuildBestNowCommand:
                    return CharacterBuildVariantService.SelectBestNow();
                case CharacterBuildVariantService.RunCharacterVisibleReplayNowCommand:
                    return CharacterBuildVariantService.RunVisibleReplayNow();
                case CampaignRuntimeGovernor.RunCampaignGovernorCycleNowCommand:
                    return CampaignRuntimeGovernor.RunCycleNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CampaignRuntimeGovernor.ShowCampaignGovernorDecisionCommand:
                    return CampaignRuntimeGovernor.ShowLastDecision()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CampaignRuntimeGovernor.PauseCampaignGovernorAutomationCommand:
                    return CampaignRuntimeGovernor.PauseAutomation("command")
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CampaignRuntimeGovernor.ResumeCampaignGovernorAutomationCommand:
                    return CampaignRuntimeGovernor.ResumeAutomation("command")
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SaveIdentityReportService.ReportSaveIdentityNowCommand:
                    return SaveIdentityReportService.ReportNow(payload, commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case ReloadSaveService.PrepareReloadCloseNowCommand:
                    return ReloadSaveService.PrepareNow(payload, commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Blocked;
                case EngineToggleAuthority.ShowEngineToggleStateCommand:
                case EngineToggleAuthority.CycleEngineToggleModeCommand:
                case EngineToggleAuthority.SetEngineToggleManualCommand:
                case EngineToggleAuthority.SetEngineToggleHybridCommand:
                case EngineToggleAuthority.SetEngineToggleAutomationCommand:
                    return EngineToggleAuthority.RunCommand(commandName, commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CampaignRuntimeRegent.ShowRuntimeRegentStateCommand:
                    return CampaignRuntimeRegent.ShowNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CampaignRouteCouncil.ConveneRouteCouncilCommand:
                    return CampaignRouteCouncil.Convene(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CampaignRouteCouncil.ShowRouteCouncilCommand:
                    return CampaignRouteCouncil.ShowLast()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case HorseMarketAtlasService.ScanHorseAtlasCommand:
                case HorseMarketAtlasService.RankHorseDestinationsCommand:
                    return HorseMarketAtlasService.RunScanNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case HorseMarketAtlasService.ShowHorseAtlasCommand:
                    return HorseMarketAtlasService.ShowLastReport()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case HerdLedgerService.AnalyzeHerdLedgerCommand:
                    return HerdLedgerService.RunAnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case HerdLedgerService.ShowHerdLedgerCommand:
                    return HerdLedgerService.ShowLast()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case PartySpeedManagementService.AnalyzePartySpeedCommand:
                    return PartySpeedManagementService.RunAnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case PartySpeedManagementService.ShowPartySpeedPlanCommand:
                    return PartySpeedManagementService.ShowLast()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CharacterBuildVariantService.DumpCharacterBuildSnapshotNowCommand:
                    return CharacterBuildVariantService.DumpSnapshotNow();
                case AutoTravelService.ShowAutoTravelChoicesCommand:
                    return AutoTravelService.ShowChoices();
                case AutoTravelService.AutoTravelToRecommendedCommand:
                    return AutoTravelService.TravelToRecommended();
                case AutoTravelService.AutoTravelChoice1Command:
                    return AutoTravelService.TravelByChoiceNumber(1);
                case AutoTravelService.AutoTravelChoice2Command:
                    return AutoTravelService.TravelByChoiceNumber(2);
                case AutoTravelService.AutoTravelChoice3Command:
                    return AutoTravelService.TravelByChoiceNumber(3);
                case AutoTravelService.AutoTravelChoice4Command:
                    return AutoTravelService.TravelByChoiceNumber(4);
                case AutoTravelService.AutoTravelChoice5Command:
                    return AutoTravelService.TravelByChoiceNumber(5);
                case TavernHeroIntelService.AnalyzeTavernHeroesCommand:
                    return TavernHeroIntelService.RunAnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case TavernHeroIntelService.ShowTavernHeroIntelCommand:
                    return TavernHeroIntelService.ShowLastIntel()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case TavernHeroRecruitmentProbeService.ProbeTavernRecruitmentApiCommand:
                    return TavernHeroRecruitmentProbeService.RunProbeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SettlementNavigationService.NavigateToSettlementTavernNowCommand:
                {
                    var navActions = new System.Collections.Generic.List<TavernHeroRecruitmentActionStep>();
                    return SettlementNavigationService.TryNavigateToTavernNow(out _, navActions)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                }
                case TavernHeroRecruitmentService.RecruitTavernHeroVisibleNowCommand:
                    if (TavernHeroRecruitmentService.RunRecruitVisibleNow(source: commandName))
                    {
                        return DevCommandResult.Success;
                    }

                    return TavernHeroRecruitmentService.LastWasGuardrailBlock
                        ? DevCommandResult.Blocked
                        : DevCommandResult.Failed;
                case TavernHeroDoctrine.SetSmithingCrewCommand:
                    return TavernHeroDoctrine.SetDoctrine(TavernHeroDoctrineKind.SmithingCrew)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case TavernHeroDoctrine.SetScoutQuartermasterCommand:
                    return TavernHeroDoctrine.SetDoctrine(TavernHeroDoctrineKind.ScoutQuartermaster)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case TavernHeroDoctrine.SetCombatEscortCommand:
                    return TavernHeroDoctrine.SetDoctrine(TavernHeroDoctrineKind.CombatEscort)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionEngine.AnalyzeCohesionOpportunitiesCommand:
                    return CohesionEngine.AnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionEngine.ShowCohesionPlanCommand:
                    return CohesionStatusReport.ShowStatusNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionExecutionDriver.RunVisibleCohesionMoveNowCommand:
                    return CohesionExecutionDriver.StartMoveNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionExecutionDriver.AbortCohesionMoveNowCommand:
                    return CohesionExecutionDriver.AbortNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionDoctrine.SetCohesionDoctrineTradeForgeCommand:
                    return CohesionDoctrine.SetDoctrine(CohesionDoctrineKind.TradeForge)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionDoctrine.SetCohesionDoctrineReliefCommand:
                    return CohesionDoctrine.SetDoctrine(CohesionDoctrineKind.Relief)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionDoctrine.SetCohesionDoctrineEscortCommand:
                    return CohesionDoctrine.SetDoctrine(CohesionDoctrineKind.Escort)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CohesionDoctrine.SetCohesionDoctrineBanditSuppressionCommand:
                    return CohesionDoctrine.SetDoctrine(CohesionDoctrineKind.BanditSuppression)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeRouteSafetyAnalyzer.AnalyzeMapTradeRouteSafetyCommand:
                    return MapTradeRouteSafetyAnalyzer.AnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeAutonomousService.RunAutonomousVisibleTradeRouteNowCommand:
                    return MapTradeAutonomousService.StartRouteNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeAutonomousService.AbortMapTradeRouteNowCommand:
                    return MapTradeAutonomousService.AbortNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeAutonomousService.ShowMapTradeRouteStatusCommand:
                    return MapTradeAutonomousService.ShowStatusNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeAutonomousService.AnalyzeTacticalConvergenceCommand:
                    CohesionDoctrine.SetDoctrine(CohesionDoctrineKind.TradeForge);
                    return CohesionEngine.AnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeAutonomousService.ShowTacticalConvergenceCommand:
                    return CohesionStatusReport.ShowStatusNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeForgeHandoffService.RunForgeHandoffAfterTradeNowCommand:
                    return MapTradeForgeHandoffService.RunHandoffNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AutonomousGuildLoopService.RunAutonomousGuildLoopNowCommand:
                    return AutonomousGuildLoopService.StartNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AutonomousGuildLoopService.AbortAutonomousGuildLoopNowCommand:
                    return AutomationAbortService.AbortAllMovementAutomationNow()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeVanillaTradeDriver.ProbeVanillaTradeExecutionNowCommand:
                    return MapTradeVanillaTradeDriver.RunProbeExecutionNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeVanillaTradeDriver.ProbePackAnimalBuyNowCommand:
                    return MapTradeVanillaTradeDriver.RunProbePackAnimalBuyNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MapTradeVanillaTradeDriver.ProbeFoodBuyNowCommand:
                    return MapTradeVanillaTradeDriver.RunProbeFoodBuyNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SmithingSmeltService.ProbeWeaponSmeltNowCommand:
                    return SmithingSmeltService.RunSmeltApiProbeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case SmithingSmeltService.RunWeaponSmeltNowCommand:
                    return SmithingSmeltService.TrySmeltOneLootWeaponNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ClanContextService.AnalyzeClanContextCommand:
                    return ClanContextService.AnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ClanContextService.ShowClanContextCommand:
                    return ClanContextService.ShowLast()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case NobleNetworkService.AnalyzeNobleNetworkCommand:
                    return NobleNetworkService.AnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case NobleNetworkService.ShowNobleNetworkCommand:
                    return NobleNetworkService.ShowLast()
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case MarriageCandidateService.AnalyzeMarriageCandidatesCommand:
                    return MarriageCandidateService.AnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CourtshipPlanService.ShowCourtshipPlanCommand:
                    return CourtshipPlanService.ShowPlanNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case ClanRoleBoardService.AnalyzeClanRolesCommand:
                    return ClanRoleBoardService.AnalyzeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case CourtshipProbeService.ProbeCourtshipApiCommand:
                    return CourtshipProbeService.RunProbeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AssistiveTownToTownProbeService.Command:
                    return AssistiveTownToTownProbeService.RunProbeNow(source: commandName)
                        ? DevCommandResult.Success
                        : DevCommandResult.Failed;
                case AssistiveLeaveTownTravelService.Command:
                    return AssistiveLeaveTownTravelService.RunNow(payload, source: commandName);
                default:
                    if (commandName != null && commandName.StartsWith(AutoTravelService.AutoTravelPrefix))
                    {
                        return AutoTravelService.TravelByName(commandName.Substring(AutoTravelService.AutoTravelPrefix.Length));
                    }

                    return DevCommandResult.Unknown;
            }
        }

        private static string ExtractAutoTravelName(string commandName)
        {
            if (string.IsNullOrWhiteSpace(commandName) || !commandName.StartsWith(AutoTravelService.AutoTravelPrefix))
            {
                return null;
            }

            return commandName.Substring(AutoTravelService.AutoTravelPrefix.Length).Trim();
        }

        private static void ListRegisteredCommands()
        {
            DebugLogger.Test("Registered dev commands:");
            foreach (var name in DevCommandRegistry.RegisteredCommandNames)
            {
                DebugLogger.Test($"  - {name}", showInGame: false);
            }

            DebugLogger.Test("Press F7 for status summary (read-only).", showInGame: false);

            InGameNotice.Info($"{ModDisplay.Name} — Commands");
            InGameNotice.Info("F7 Status | F8 Commands");
            InGameNotice.Info("F9 Daily tick | F10 Fast-forward | F11 Gold test");
            InGameNotice.Info("Ctrl+Alt+M Market intel | Ctrl+Alt+R Rank forge | Ctrl+Alt+G Guild loop");
            InGameNotice.Info("Ctrl+Alt+N Become a kingdom / open Kingdom screen");
            InGameNotice.Info("Ctrl+Alt+A Fill all owned garrisons (campaign map or settlement menu)");
            InGameNotice.Info("Ctrl+Alt+E Start battle in siege/encounter menu; press Ready at deployment");
            InGameNotice.Info("Inbox: AnalyzeFood | RunSmithingRestPlanNow | RunBlacksmithAutomationNow | ShowCharacterDoctrine");
            InGameNotice.Info("Travel: ShowAutoTravelChoices, AutoTravelChoice1-5, AutoTravel:<town>");
            InGameNotice.Info("Tavern: AnalyzeTavernHeroes, NavigateToSettlementTavernNow, RecruitTavernHeroVisibleNow");
            InGameNotice.Info("Messages appear in lower-left feed. Logs contain full detail.");

            CommandSurfaceService.WriteCommandSurface(DevCommandRegistry.ListScenariosCommand);
        }

        private static bool IsAutoCharacterBuildNonMutationCommand(string commandName)
        {
            return commandName == CharacterDoctrineService.ShowCharacterDoctrineCommand
                || commandName == AutoCharacterBuildService.ShowAutoCharacterBuildProfilesCommand
                || commandName == AutoCharacterBuildService.ShowAutoCharacterBuildProfileCommand
                || commandName == AutoCharacterBuildService.SetAutoCharacterBuildForgeQuartermasterWarlordCommand
                || commandName == AutoCharacterBuildService.SetAutoCharacterBuildSmithEconomistCommand
                || commandName == AutoCharacterBuildService.SetAutoCharacterBuildKingdomFounderCommand
                || commandName == AutoCharacterBuildService.SetAutoCharacterBuildStewardSurgeonEngineerCommand
                || commandName == AutoCharacterBuildService.SetAutoCharacterBuildWarCaptainCommand
                || commandName == AutoCharacterBuildService.SetAutoCharacterBuildLightTouchVanillaPlusCommand
                || commandName == AutoCharacterBuildService.SetAutoCharacterBuildShadowTraderCommand
                || commandName == CharacterBuildVariantService.BuildCharacterChoiceCatalogNowCommand
                || commandName == CharacterBuildVariantService.GenerateCharacterBuildCandidatesNowCommand
                || commandName == CharacterBuildVariantService.SelectCharacterBuildBestNowCommand
                || commandName == CharacterBuildVariantService.RunCharacterVisibleReplayNowCommand
                || commandName == CharacterBuildVariantService.DumpCharacterBuildSnapshotNowCommand;
        }

        private static bool IsTavernDoctrineCommand(string commandName)
        {
            return commandName == TavernHeroDoctrine.SetSmithingCrewCommand
                || commandName == TavernHeroDoctrine.SetScoutQuartermasterCommand
                || commandName == TavernHeroDoctrine.SetCombatEscortCommand;
        }

        // Emits a command lifecycle runtime event. The commandId pairs started <-> completed/failed so the
        // offline economic-loop certifier can prove no command.started was orphaned.
        private static void EmitCommandEvent(
            string type,
            string commandId,
            string commandName,
            DevCommandResult? result = null,
            string reason = null,
            AssistiveCommandInboxPayload context = null)
        {
            var payload = "{\"commandId\":\"" + JsonEscape(commandId)
                + "\",\"command\":\"" + JsonEscape(commandName) + "\""
                + ",\"runId\":" + JsonString(context?.RunId)
                + ",\"correlationId\":" + JsonString(context?.CorrelationId)
                + ",\"requestedUtc\":" + JsonString(context?.RequestedUtc)
                + (result.HasValue ? ",\"result\":\"" + result.Value + "\"" : string.Empty)
                + "}";
            AutomationRuntimeEventEmitter.Emit(
                type,
                sessionId: context?.RunId,
                reason: reason,
                payloadJson: payload);
        }

        private static string JsonEscape(string value) =>
            (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");

        private static string JsonString(string value) =>
            value == null ? "null" : "\"" + JsonEscape(value) + "\"";
    }
}
