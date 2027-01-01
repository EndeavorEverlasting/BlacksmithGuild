using BlacksmithGuild.CampaignRuntime;
using BlacksmithGuild.ClanPatrol;
using BlacksmithGuild.Cohesion;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.QuickStart;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.GuildLoop;
using BlacksmithGuild.MapTrade;
using BlacksmithGuild.Market;
using BlacksmithGuild.Treasury;
using BlacksmithGuild.Workshops;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;

namespace BlacksmithGuild.Behaviors
{
    public sealed class BlacksmithGuildCampaignBehavior : CampaignBehaviorBase
    {
        private bool _hasRunGoldTest;
        private bool _loggedGoldTestBlock;
        private string _lastDriverBlockKey;
        private int _goldDeficitGuardAnchor = GoldDeficitGuardService.NoAnchor;

        public BlacksmithGuildCampaignBehavior()
        {
            GoldDeficitGuardService.ResetForCampaign();
            ClanPatrolService.ResetForCampaign();
        }

        public void PollGoldDeficitGuard()
        {
            GoldDeficitGuardService.Poll(ref _goldDeficitGuardAnchor);
        }

        internal static void ResetCampaignMapReadyAnnouncement()
        {
            CampaignMapReadyOrchestrator.ResetForNewCampaign();
        }

        public override void RegisterEvents()
        {
            CampaignEvents.DailyTickEvent.AddNonSerializedListener(this, OnDailyTick);
            CampaignEvents.TickEvent.AddNonSerializedListener(this, OnCampaignTick);
            CampaignEvents.SettlementEntered.AddNonSerializedListener(this, OnSettlementEntered);
            CampaignEvents.OnSettlementOwnerChangedEvent.AddNonSerializedListener(this, OnSettlementOwnerChanged);
            CampaignEvents.NewCompanionAdded.AddNonSerializedListener(this, OnNewCompanionAdded);
            CampaignEvents.OnHeroJoinedPartyEvent.AddNonSerializedListener(this, OnHeroJoinedParty);
            CampaignEvents.OnHeroChangedClanEvent.AddNonSerializedListener(this, OnHeroChangedClan);
            CampaignEvents.HeroCreated.AddNonSerializedListener(this, OnHeroCreated);
            CampaignEvents.OnGivenBirthEvent.AddNonSerializedListener(this, OnGivenBirth);
        }

        private void OnNewCompanionAdded(Hero hero)
        {
            BlacksmithGuild.DevTools.AutoCharacterBuild.HeroArmorConfigurationService.OnHeroJoined(hero, "event:new-companion");
            BlacksmithGuild.DevTools.AutoCharacterBuild.CompanionProgressionParityService.OnHeroJoined(hero, "event:new-companion");
        }

        private void OnHeroJoinedParty(Hero hero, MobileParty party)
        {
            if (party != null && ReferenceEquals(party, MobileParty.MainParty))
            {
                BlacksmithGuild.DevTools.AutoCharacterBuild.HeroArmorConfigurationService.OnHeroJoined(hero, "event:hero-joined-party");
                BlacksmithGuild.DevTools.AutoCharacterBuild.CompanionProgressionParityService.OnHeroJoined(hero, "event:hero-joined-party");
            }
        }

        private void OnHeroChangedClan(Hero hero, Clan clan)
        {
            BlacksmithGuild.DevTools.AutoCharacterBuild.HeroArmorConfigurationService.OnHeroJoined(hero, "event:hero-changed-clan");
            BlacksmithGuild.DevTools.AutoCharacterBuild.CompanionProgressionParityService.OnHeroJoined(hero, "event:hero-changed-clan");
        }

        private void OnHeroCreated(Hero hero, bool isInitial)
        {
            BlacksmithGuild.DevTools.AutoCharacterBuild.HeroAutoProvisionService.OnHeroCreated(hero, isInitial);
        }

        private void OnGivenBirth(Hero mother, System.Collections.Generic.List<Hero> children, int stillbornCount)
        {
            BlacksmithGuild.DevTools.AutoCharacterBuild.HeroAutoProvisionService.OnGivenBirth(mother, children, stillbornCount);
        }

        private void OnSettlementEntered(MobileParty party, Settlement settlement, Hero hero)
        {
            WorkshopProfitWatchService.OnSettlementEntered(party, settlement, hero);
            GoodsPriceWatchService.OnSettlementEntered(party, settlement, hero);
        }

        private void OnSettlementOwnerChanged(
            Settlement settlement,
            bool openToClaim,
            Hero newOwner,
            Hero oldOwner,
            Hero capturerHero,
            ChangeOwnerOfSettlementAction.ChangeOwnerOfSettlementDetail detail)
        {
            SettlementDefenseService.OnSettlementOwnerChanged(
                settlement,
                openToClaim,
                newOwner,
                oldOwner,
                capturerHero,
                detail);
        }

        private void OnDailyTick()
        {
            BlacksmithGuild.Trainer.PregnancyMultiBirthPatch.RunAutoBirthOnDailyTick();
            GameReadinessService.RunPreflightWhenReady();
            TreasuryDeltaWatchService.OnDailyTick();
            WorkshopProfitWatchService.OnDailyTick();
            GoodsPriceWatchService.OnDailyTick();
            SettlementDefenseService.OnDailyTick();
            ClanPatrolService.OnDailyTick();
            BlacksmithGuild.DevTools.AutoCharacterBuild.HeroArmorConfigurationService.OnDailyTick();
            BlacksmithGuild.DevTools.AutoCharacterBuild.CompanionProgressionParityService.OnDailyTick();

            if (!DevToolsConfig.AutoRunGoldTestOnDailyTick || _hasRunGoldTest)
            {
                return;
            }

            GameSessionState.Refresh();

            if (!GameSessionState.IsCampaignMapReady)
            {
                if (!_loggedGoldTestBlock)
                {
                    _loggedGoldTestBlock = true;
                    DebugLogger.Test(
                        $"DailyTick gold test blocked: campaign map not ready ({GameSessionState.GetCampaignMapBlockDetail()})",
                        showInGame: false
                    );
                }

                return;
            }

            if (GameReadinessService.Verdict == PreflightVerdict.Fail)
            {
                if (!_loggedGoldTestBlock)
                {
                    _loggedGoldTestBlock = true;
                    var reason = GameReadinessService.BlockReason;
                    DebugLogger.Test(
                        $"DailyTick gold test blocked because preflight failed: {reason}",
                        showInGame: false
                    );
                    ForgeStatus.SetTest(EconomyTestScenarios.RichPlayerEconomyTestName, "BLOCKED", reason);
                }

                return;
            }

            _hasRunGoldTest = true;
            DevCommandBus.TryRun(EconomyTestScenarios.RichPlayerEconomyTestName, "daily-tick-auto");
        }

        private void OnCampaignTick(float dt)
        {
            if (!DevToolsConfig.DevToolsEnabled || Campaign.Current == null)
            {
                return;
            }

            var tickCostStartedAt = TickCostProfiler.Start();
            GameSessionState.Refresh();
            TickCostProfiler.Stop("GameSessionState.Refresh", tickCostStartedAt);

            if (!GameSessionState.IsMainHeroReady)
            {
                return;
            }

            if (!GameSessionState.IsCampaignSessionReady)
            {
                return;
            }

            tickCostStartedAt = TickCostProfiler.Start();
            CampaignMapReadyOrchestrator.OnCampaignTick(dt);
            TickCostProfiler.Stop("CampaignMapReadyOrchestrator.OnCampaignTick", tickCostStartedAt);

            if (!CampaignMapReadyOrchestrator.ImmediateHooksCompleted)
            {
                return;
            }

            tickCostStartedAt = TickCostProfiler.Start();
            SettlementDefenseService.OnCampaignTick();
            TickCostProfiler.Stop("SettlementDefenseService.OnCampaignTick", tickCostStartedAt);

            tickCostStartedAt = TickCostProfiler.Start();
            ClanPatrolService.OnCampaignTick();
            TickCostProfiler.Stop("ClanPatrolService.OnCampaignTick", tickCostStartedAt);

            tickCostStartedAt = TickCostProfiler.Start();
            var autonomousDriversBlocked = LaunchPathInference.AreAutonomousDriversBlocked(
                CampaignMapReadyOrchestrator.ImmediateHooksCompleted,
                CampaignMapReadyOrchestrator.IsPostMapReadyStabilizationWindow);
            TickCostProfiler.Stop("LaunchPathInference.AreAutonomousDriversBlocked", tickCostStartedAt);

            if (autonomousDriversBlocked)
            {
                LogDriverBlockedOnce();
                return;
            }

            RuntimeTrace.Run("CampaignTick", "AutonomousDrivers", () =>
            {
                var segmentStartedAt = TickCostProfiler.Start();
                CampaignRuntimeGovernor.OnCampaignTick();
                TickCostProfiler.Stop("CampaignRuntimeGovernor.OnCampaignTick", segmentStartedAt);

                segmentStartedAt = TickCostProfiler.Start();
                TreasuryDeltaWatchService.ProcessPendingSnapshot();
                TickCostProfiler.Stop("TreasuryDeltaWatchService.ProcessPendingSnapshot", segmentStartedAt);

                segmentStartedAt = TickCostProfiler.Start();
                AutoTravelService.OnCampaignTick();
                TickCostProfiler.Stop("AutoTravelService.OnCampaignTick", segmentStartedAt);

                segmentStartedAt = TickCostProfiler.Start();
                CohesionExecutionDriver.OnCampaignTick();
                TickCostProfiler.Stop("CohesionExecutionDriver.OnCampaignTick", segmentStartedAt);

                segmentStartedAt = TickCostProfiler.Start();
                MapTradeAutonomousService.OnCampaignTick();
                TickCostProfiler.Stop("MapTradeAutonomousService.OnCampaignTick", segmentStartedAt);

                segmentStartedAt = TickCostProfiler.Start();
                AutonomousGuildLoopService.OnCampaignTick();
                TickCostProfiler.Stop("AutonomousGuildLoopService.OnCampaignTick", segmentStartedAt);
            });
        }

        private void LogDriverBlockedOnce()
        {
            var key =
                $"{LaunchPathInference.GetPathLabel()}|{CampaignSetupStateTracker.Phase}|stabilization={CampaignMapReadyOrchestrator.IsPostMapReadyStabilizationWindow}";
            if (string.Equals(_lastDriverBlockKey, key, System.StringComparison.Ordinal))
            {
                return;
            }

            _lastDriverBlockKey = key;
            DebugLogger.Test(
                $"[TBG TRACE] area=CampaignTick op=AutonomousDrivers stage=blocked path={LaunchPathInference.GetPathLabel()} phase={CampaignSetupStateTracker.Phase}",
                showInGame: false);
        }

        public override void SyncData(IDataStore dataStore)
        {
            if (dataStore == null)
            {
                return;
            }

            dataStore.SyncData("BlacksmithGuild_GoldDeficitGuardAnchor", ref _goldDeficitGuardAnchor);
            ClanPatrolService.SyncData(dataStore);
        }
    }
}
