using BlacksmithGuild.Behaviors;
using BlacksmithGuild.Deployment;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Automation;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.QuickStart;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.Forge;
using BlacksmithGuild.MapTrade;
using BlacksmithGuild.Smithing;
using BlacksmithGuild.Trainer;
using System.Collections.Generic;
using TaleWorlds.CampaignSystem;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.MountAndBlade;

namespace BlacksmithGuild
{
    public sealed class SubModule : MBSubModuleBase
    {
        private const string ForgeLitMessage =
            "[The Blacksmith Guild] Mod loaded. The forge is lit.";

        private float _inboxPollAccumulator;
        private static bool _afterFlushWriteTraced;
        private int _refreshGenerationAtCampaignTick;

        protected override void OnSubModuleLoad()
        {
            base.OnSubModuleLoad();
            ForgeStatus.SetModLoaded(true);
            RuntimeLifecycleWriter.OnModuleLoaded();
            AutomationPreviousRunNotice.TryShow();
            DevToolsConfig.TryLoadMapReadyBisectFromEnvironment();
            PendingReloadWatcher.OnModuleLoad();
            CharacterBuildVariantConfigService.TryLoadAtStartup();
            AgentIterationConfigService.TryLoadAtStartup();
            FocusContinuityService.OnModuleLoad();
            DisplayCoexistenceService.OnModuleLoad();
            TeleportClickGuard.TryInstall();
            HideoutPinUiPatch.TryInstall();
            TbgMapNotificationService.TryInstall();
            AutoDeployFormationClasses.TryInstall(force: true);
            ForgeStatus.SetStep("module_load", "PASS");
            HotkeyTraceService.LogVersionAtStartup();
            try
            {
                CommandLineFunctionality.CollectCommandLineFunctions();
            }
            catch
            {
            }

            AutoCharacterCreationPatches.TryApply();
            ModuleMismatchAutoConfirmService.TryApply();
            CompanionSmithingQueuePatches.TryApply();
            BlacksmithItemAuthorshipPatches.TryApply();
            ClanProtectionService.TryApply();
            GuildLog.Info("module loaded.", showInGame: false);
        }

        protected override void OnBeforeInitialModuleScreenSetAsRoot()
        {
            base.OnBeforeInitialModuleScreenSetAsRoot();
            FocusContinuityService.OnLifecycle("OnBeforeInitialModuleScreenSetAsRoot");
            AutoCharacterCreationPatches.TryApply();
            ModuleMismatchAutoConfirmService.TryApply();
        }

        protected override void OnNewModuleLoad()
        {
            base.OnNewModuleLoad();
            FocusContinuityService.OnLifecycle("OnNewModuleLoad");
        }

        public override void OnConfigChanged()
        {
            base.OnConfigChanged();
            FocusContinuityService.OnLifecycle("OnConfigChanged");
        }

        protected override void OnBeforeGameStart(MBGameManager mbGameManager, List<string> disabledModules)
        {
            base.OnBeforeGameStart(mbGameManager, disabledModules);
            FocusContinuityService.OnLifecycle("OnBeforeGameStart");
        }

        protected override void OnApplicationTick(float dt)
        {
            base.OnApplicationTick(dt);

            HideoutPinUiPatch.TryInstall();
            TbgMapNotificationService.TryInstall();
            AutoDeployFormationClasses.TryInstall();
            AutoDeployFormationClasses.Poll();
            PendingReloadWatcher.Poll(dt);
            ReloadSaveService.Poll(dt);
            FocusContinuityService.Poll(dt);
            DisplayCoexistenceService.Poll();
            TeleportService.MaintainPostTeleportHold();
            CampaignSetupStateTracker.Poll(dt);
            CampaignMapReadyOrchestrator.OnApplicationTick(dt);
            CharacterCreationAttachService.OnApplicationTick(dt);
            if (IsCampaignActive())
            {
                var goldDeficitGuardBehavior = Campaign.Current.GetCampaignBehavior<BlacksmithGuildCampaignBehavior>();
                goldDeficitGuardBehavior?.PollGoldDeficitGuard();
                TrainerModelService.EnsureApplied(forceReload: false);
                HeroNamingService.EnsureMainHeroNamedIfBlank();
            }

            if (!DevToolsConfig.DevToolsEnabled)
            {
                return;
            }

            if (IsCampaignActive())
            {
                RuntimeLifecycleWriter.OnFrameHeartbeat();

                if (!_afterFlushWriteTraced)
                {
                    _afterFlushWriteTraced = true;
                    RuntimeTrace.Run("SubModule", "AfterFlushWrite", () => { });
                }

                MapTransitionGuard.TraceGuardCheck("CampaignTick");

                GameSessionState.Refresh();
                _refreshGenerationAtCampaignTick = GameSessionState.RefreshGeneration;

                var operatorInputActive = OperatorModeService.IsOperatorInputActive();
                AutoTravelConsentService.OnRealtimeTick();
                AutoTravelService.OnRealtimeTick();
                if (operatorInputActive)
                {
                    MapTradeAutonomousService.HoldForOperator();
                }
                else
                {
                    MapTradeAutonomousService.OnRealtimeTick();
                }

                BlacksmithingStaminaLoopService.OnRealtimeTick();
                BlacksmithingAutopilotService.OnRealtimeTick();
                PartyRescueService.OnRealtimeTick();
                WarResponseService.OnRealtimeTick();
                if (!operatorInputActive)
                {
                    CraftingOrderService.OnRealtimeTick();
                }

                if (!CampaignMapReadyOrchestrator.ImmediateHooksCompleted
                    && CampaignMapReadyOrchestrator.ShouldRunOrchestratorTick())
                {
                    CampaignMapReadyOrchestrator.OnCampaignTick(dt);
                }
                else if (CampaignMapReadyOrchestrator.ImmediateHooksCompleted
                    && GameSessionState.IsMainHeroReady
                    && GameSessionState.IsCampaignSessionReady)
                {
                    CampaignMapReadyOrchestrator.OnCampaignTick(dt);
                }

                if (!MapTransitionGuard.ShouldDeferHeavyCampaignTouch()
                    && CampaignMapReadyOrchestrator.ImmediateHooksCompleted
                    && GameSessionState.IsCampaignSessionReady)
                {
                    RuntimeTrace.Run("SubModule", "NextOperation", () => DevHotkeyHandler.Poll());
                }
            }

            _inboxPollAccumulator += dt;
            if (_inboxPollAccumulator < 0.5f)
            {
                return;
            }

            _inboxPollAccumulator = 0f;
            var campaignActive = IsCampaignActive();
            var guardDeferred = MapTransitionGuard.ShouldDeferHeavyCampaignTouch();
            if (campaignActive
                && !guardDeferred
                && GameSessionState.RefreshGeneration != _refreshGenerationAtCampaignTick)
            {
                GameSessionState.Refresh();
            }

            var inboxPollDue = campaignActive
                && !guardDeferred
                && ((GameSessionState.IsCampaignSessionReady
                        && CampaignMapReadyOrchestrator.ImmediateHooksCompleted
                        && !CampaignMapReadyOrchestrator.IsPostMapReadyStabilizationWindow)
                    || (GameSessionState.IsMissionActiveForTrace()
                        && DevCommandFileInbox.HasPendingReloadCloseRequest()));
            if (inboxPollDue)
            {
                RuntimeTrace.Run("SubModule", "NextOperation", DevCommandFileInbox.Poll);
            }
            else
            {
                // Keep the lightweight status heartbeat fresh during missions, loading,
                // stabilization, and settlement menus even when full inbox polling waits.
                if (campaignActive && !guardDeferred && GameSessionState.IsMainHeroReady)
                {
                    RuntimeTrace.RunSafe("StatusFlush", "NextOperationHeartbeat", () => GameSessionState.SyncForgeStatus());
                }

                if (GameSessionState.IsCampaignLoaded)
                {
                    RuntimeTrace.Run("SubModule", "NextOperation", DevCommandFileInbox.PollDeferredTeleport);
                }
            }
        }

        private static bool IsCampaignActive()
        {
            try
            {
                return Campaign.Current != null;
            }
            catch
            {
                return false;
            }
        }

        protected override void OnGameStart(Game game, IGameStarter gameStarterObject)
        {
            base.OnGameStart(game, gameStarterObject);
            FocusContinuityService.OnLifecycle("OnGameStart");

            if (game.GameType is Campaign)
            {
                try
                {
                    var campaignStarter = (CampaignGameStarter)gameStarterObject;
                    campaignStarter.AddBehavior(new BlacksmithGuildCampaignBehavior());
                    TrainerModelService.RegisterModels(campaignStarter);

                    GuildLog.Display(ForgeLitMessage);
                    ForgeStatus.SetTest("forge_lit", "PASS");
                }
                catch (System.Exception ex)
                {
                    ForgeStatus.RecordError($"Campaign start failed: {ex.Message}");
                    GuildLog.Info($"[TBG ERROR] Campaign start failed: {ex.Message}", showInGame: false);
                }
            }
        }
        public override void OnGameLoaded(Game game, object initializerObject)
        {
            base.OnGameLoaded(game, initializerObject);
            FocusContinuityService.OnLifecycle("OnGameLoaded");
        }

        public override void OnAfterGameLoaded(Game game)
        {
            base.OnAfterGameLoaded(game);
            FocusContinuityService.OnLifecycle("OnAfterGameLoaded");
        }

        public override void OnNewGameCreated(Game game, object initializerObject)
        {
            base.OnNewGameCreated(game, initializerObject);
            FocusContinuityService.OnLifecycle("OnNewGameCreated");
        }

        public override void BeginGameStart(Game game)
        {
            base.BeginGameStart(game);
            FocusContinuityService.OnLifecycle("BeginGameStart");
        }

        public override void OnCampaignStart(Game game, object starterObject)
        {
            base.OnCampaignStart(game, starterObject);
            FocusContinuityService.OnLifecycle("OnCampaignStart");
        }

        public override void OnGameInitializationFinished(Game game)
        {
            base.OnGameInitializationFinished(game);
            FocusContinuityService.OnLifecycle("OnGameInitializationFinished");
        }

        public override void OnGameEnd(Game game)
        {
            base.OnGameEnd(game);
            FocusContinuityService.OnLifecycle("OnGameEnd");
        }

        public override void OnInitialState()
        {
            base.OnInitialState();
            FocusContinuityService.OnLifecycle("OnInitialState");
        }

        public override void OnBeforeMissionBehaviorInitialize(Mission mission)
        {
            base.OnBeforeMissionBehaviorInitialize(mission);
            FocusContinuityService.OnLifecycle("OnBeforeMissionBehaviorInitialize");
            AutoDeployFormationClasses.TryInstall(force: true);
        }

        public override void OnMissionBehaviorInitialize(Mission mission)
        {
            base.OnMissionBehaviorInitialize(mission);
            try
            {
                // Battle orders: deployment arrangement + advance, and advance on reinforcements.
                mission.AddMissionBehavior(new BlacksmithGuild.Deployment.BattleOrderMissionBehavior());
            }
            catch (System.Exception ex)
            {
                GuildLog.Info("[TBG BATTLE ORDERS] add behavior failed: " + ex.Message, showInGame: false);
            }
        }

        public override void OnSubModuleActivated()
        {
            base.OnSubModuleActivated();
            FocusContinuityService.OnLifecycle("OnSubModuleActivated");
        }

        public override void OnSubModuleDeactivated()
        {
            base.OnSubModuleDeactivated();
            FocusContinuityService.OnModuleDeactivated();
        }

        protected override void OnSubModuleUnloaded()
        {
            FocusContinuityService.OnModuleUnload();
            RuntimeLifecycleWriter.RecordGracefulShutdown("module_unloaded");
            base.OnSubModuleUnloaded();
        }
    }
}
