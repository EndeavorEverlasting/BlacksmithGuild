using BlacksmithGuild.Behaviors;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Automation;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.QuickStart;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.MapTrade;
using BlacksmithGuild.Trainer;
using TaleWorlds.CampaignSystem;
using TaleWorlds.Core;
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
            ForgeStatus.SetStep("module_load", "PASS");
            DevToolsConfig.TryLoadMapReadyBisectFromEnvironment();
            PendingReloadWatcher.OnModuleLoad();
            CharacterBuildVariantConfigService.TryLoadAtStartup();
            AgentIterationConfigService.TryLoadAtStartup();
            FocusContinuityService.OnModuleLoad();
            HotkeyTraceService.LogVersionAtStartup();
            AutoCharacterCreationPatches.TryApply();
            ModuleMismatchAutoConfirmService.TryApply();
            GuildLog.Info("module loaded.", showInGame: false);
        }

        protected override void OnBeforeInitialModuleScreenSetAsRoot()
        {
            base.OnBeforeInitialModuleScreenSetAsRoot();
            AutoCharacterCreationPatches.TryApply();
            ModuleMismatchAutoConfirmService.TryApply();
        }

        protected override void OnApplicationTick(float dt)
        {
            base.OnApplicationTick(dt);

            PendingReloadWatcher.Poll(dt);
            FocusContinuityService.Poll(dt);
            CampaignSetupStateTracker.Poll(dt);
            CampaignMapReadyOrchestrator.OnApplicationTick(dt);
            CharacterCreationAttachService.OnApplicationTick(dt);
            if (IsCampaignActive())
            {
                TrainerModelService.EnsureApplied(forceReload: false);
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

                AutoTravelService.OnRealtimeTick();
                MapTradeAutonomousService.OnRealtimeTick();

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
            if (IsCampaignActive()
                && !MapTransitionGuard.ShouldDeferHeavyCampaignTouch()
                && GameSessionState.RefreshGeneration != _refreshGenerationAtCampaignTick)
            {
                GameSessionState.Refresh();
            }

            if (!MapTransitionGuard.ShouldDeferHeavyCampaignTouch()
                && GameSessionState.IsCampaignSessionReady
                && CampaignMapReadyOrchestrator.ImmediateHooksCompleted
                && !CampaignMapReadyOrchestrator.IsPostMapReadyStabilizationWindow)
            {
                RuntimeTrace.Run("SubModule", "NextOperation", DevCommandFileInbox.Poll);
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
        protected override void OnSubModuleUnloaded()
        {
            RuntimeLifecycleWriter.RecordGracefulShutdown("module_unloaded");
            base.OnSubModuleUnloaded();
        }
    }
}
