using System;
using BlacksmithGuild.Cohesion;
using BlacksmithGuild.DevTools.AutoCharacterBuild;

namespace BlacksmithGuild.DevTools
{
    public static class DevToolsConfig
    {
        public static bool DevToolsEnabled = true;

        /// <summary>When true, forge smoke / treasury / character-build hooks run on the tick after map-ready.</summary>
        public static bool MapReadyDeferHeavyHooks = true;

        /// <summary>Bisect mask; override with env TBG_MAP_READY_HOOK_MASK (hex, e.g. 0x1FF).</summary>
        public static MapReadyHookFlags MapReadyHookMask = MapReadyHookFlags.All;

        public static void TryLoadMapReadyBisectFromEnvironment()
        {
            var raw = Environment.GetEnvironmentVariable("TBG_MAP_READY_HOOK_MASK");
            if (string.IsNullOrWhiteSpace(raw))
            {
                return;
            }

            raw = raw.Trim();
            if (raw.StartsWith("0x", StringComparison.OrdinalIgnoreCase))
            {
                raw = raw.Substring(2);
            }

            if (int.TryParse(raw, System.Globalization.NumberStyles.HexNumber, null, out var hexValue))
            {
                MapReadyHookMask = (MapReadyHookFlags)hexValue;
                return;
            }

            if (Enum.TryParse(raw, true, out MapReadyHookFlags named))
            {
                MapReadyHookMask = named;
            }
        }
        public const bool AutoRunGoldTestOnDailyTick = false;
        public static bool AutoSkipCharacterCreation = true;

        /// <summary>Attach mode only: skip the SandBox campaign intro cutscene while creation advance stays off.</summary>
        public static bool SkipCampaignIntroInAttachMode = false;
        public static bool AutoLaunchFromMainMenu = true;
        public static bool AutoLoadDevSave = true;
        public static bool AutoLoadDevSaveOnStartNewGame = false;
        public static CharacterLegitimacyMode LegitimacyMode = CharacterLegitimacyMode.VanillaLegit;
        public static bool AssistiveMode = true;
        // Hold Bannerlord's native "Stop Game on Focus Lost" option off so the campaign and the
        // autonomous loop keep running while the operator uses Chrome, FreeBuff, or other apps.
        public static bool KeepGameRunningWhenUnfocused = true;
        public static bool CharacterCreationVisibleMode = true;
        public static int CharacterCreationDecisionPauseMs = 750;
        public static bool AutoApplyCharacterBuild = false;
        public static bool CharacterBuildCatalogMode = false;
        public static string CharacterBuildTestSavePrefix = "TBG_AI_AUTHORED_";
        public static bool HotkeyTraceEnabled = true;
        public static bool HotkeyTraceVisibleKeys = false;
        public static bool LegacyF12MarketHotkey = false;

        public static bool AgentAutoLoop = false;
        public static bool TavernHeroVisibleMode = true;
        public static int TavernHeroDecisionPauseMs = 750;
        public static int TavernHeroSafeGoldReserve = 500;
        public static int TavernHeroMaxRecruitmentsPerCommand = 1;
        public static bool TavernHeroAllowDirectInjection = false;
        public static bool TavernHeroRequireDisposableSaveForRecruit = true;

        public static bool MapTradeAutonomousMode = false;
        public static bool MapTradeVisibleMode = true;
        public static int MapTradeDecisionPauseMs = 500;
        public static int MapTradeMaxTradeHops = 3;
        public static int MapTradeMaxItemTypesPerHop = 2;
        public static float MapTradeMaxTravelDurationHours = 72f;
        public static float MapTradeMaxRouteDistance = 160f;
        public static int MapTradeSafeGoldReserve = 500;
        public static int MapTradeMaxGoldSpendPercent = 50;
        public static int MapTradeTargetCapacityBufferPercent = 25;
        public static bool MapTradePreferSmithingInputs = true;
        public static bool MapTradeAllowMaterialProcurementAtSmallLoss = true;
        public static int MapTradeMaxMaterialProcurementLoss = 150;
        public static int MapTradeMinimumProfitForNonSmithingTrade = 25;
        public static bool MapTradeUseArmyPressureWindows = true;
        public static bool MapTradeAllowLikelyArmyWindows = true;
        public static bool MapTradeUseTacticalConvergence = true;
        public static bool MapTradeConvergenceStrictSafety = false;
        public static float MapTradeMinimumStrengthRatioToEngage = 1.05f;
        public static float MapTradeMinimumStrengthRatioToHold = 0.85f;
        public static float MapTradeMaxConvergenceWindowHours = 8f;
        public static float MapTradeMaxRendezvousDistance = 35f;
        public static float MapTradeAvoidHostileRadius = 14f;
        public static float MapTradeAbortHostileRadius = 6f;
        public static float MapTradeArmyPressureScanRadius = 30f;
        public static float MapTradeMinimumProtectorStrengthRatio = 1.75f;
        public static bool MapTradeAllowWaitForSafetyWindow = true;
        public static float MapTradeMaxWaitForSafetyWindowHours = 8f;
        public static bool MapTradeAllowDuckIntoTown = true;
        public static bool MapTradeAllowReroute = true;
        public static bool MapTradeAllowReturnToOrigin = true;
        public static bool MapTradeAllowDirectInventoryMutation = false;
        public static bool MapTradeAllowDirectGoldMutation = false;
        public static bool MapTradeAllowTeleport = false;
        public static bool MapTradeAutoRunForgeHandoff = true;

        /// <summary>Strangler cutover: mainline smithing automation tries the generalized planner first and falls back to the legacy bounded flow when the planner executes nothing.</summary>
        public static bool BlacksmithingPlannerMainline = true;

        public static float CohesionMinimumEngageRatio = 1.05f;
        public static float CohesionMinimumSurvivalRatio = 0.85f;
        public static float CohesionMinimumShadowRatio = 0.50f;
        public static float CohesionMaxWindowHours = 8f;
        public static float CohesionMaxRallyDistance = 35f;
        public static float CohesionMinEscapeMarginHours = 0.25f;
        public static float CohesionScanRadius = 35f;
        // Diagnostic-only status JSON posture scans can touch native party state during the
        // fragile post-load attach window. Keep disabled unless explicitly debugging posture data.
        public static bool FactionPowerPostureStatusScanEnabled = false;
        public static bool CohesionAllowLikelyWindows = true;
        public static bool CohesionAllowPlayerOnlyExecution = true;
        public static bool CohesionAllowClanPartyCommands = true;
        public static bool CohesionAutoCombat = false;
        public static int CohesionDecisionPauseMs = 500;
        public static CohesionDoctrineKind CohesionDefaultDoctrine = CohesionDoctrineKind.TradeForge;

        public static bool GuildLoopAutonomousMode = false;
        // Default 1 cycle per RunAutonomousGuildLoopNow; set 2–3 for multi-cycle cert.
        public static int GuildLoopMaxCyclesPerCommand = 1;
        public static bool GuildLoopAutoRunForgeHandoff = true;
        public static bool GuildLoopPreferSmithingInputs = true;
        public static bool GuildLoopAllowTravelOnlyIfTradeBlocked = true;
        public static bool GuildLoopProbeWeaponSmeltOnStart = true;
        // 006C-4b: after buy at buy town, auto-ride to SellSettlement for spread missions.
        public static bool GuildLoopAutoTravelToSellTown = false;
        public static bool MapTradeAutoTravelToSellTown = false;

        // Governor spine ships disabled for autonomous takeover until live cert proves branch policy.
        public static bool CampaignRuntimeGovernorAutonomousMode = false;
        public static int CampaignRuntimeGovernorDecisionIntervalMs = 4000;
        public static bool CampaignRuntimeGovernorAllowBoundedExecution = false;

        // Low-noise campaign tick profiler. Writes JSON only after slow segments or optional periodic snapshots.
        public static bool TickCostProfilerEnabled = true;
        public static double TickCostProfilerSlowThresholdMs = 8.0;
        public static int TickCostProfilerMinWriteIntervalMs = 1000;
        public static bool TickCostProfilerWritePeriodicSnapshots = false;

        // Horse Atlas read-only intelligence: lay-of-land scan defaults.
        public static BlacksmithGuild.HorseMarket.HorseMarketAtlasMode HorseMarketAtlasMode =
            BlacksmithGuild.HorseMarket.HorseMarketAtlasMode.LayOfLandScan;
        public static int HorseMarketAtlasFreshnessHours = 24;
        public static int HorseMarketAtlasMaxDestinationCount = 5;
        public static int HerdLedgerFreshnessHours = 6;

        // 5 = every weapon tier the smithy offers (tier 1..5) can be bought and smelted; the
        // filter stays as the single bound for the smelt path (see SmithingLootWeaponScanner).
        public static int SmithingSmeltMaxWeaponTier = 5;
        public static int SmithingSmeltMaxPerInvocation = 1;
        public static bool SmithingSmeltRequireLootOnly = true;

        // Settlement defense fills automatically after reload and after a player conquest,
        // but only on a safe console surface after 3000 ms of operator idle. The manual
        // native commands (tbg.auto_garrison, tbg.replenish_cavalry, tbg.replenish_all) stay available.
        public static bool AutoGarrisonOwnedFiefs = true;
        public static bool AutoReplenishCavalryOnConquest = true;
        public static bool AutoReplenishCavalryOnDailyTick = false;

        // War-response life cycle: respond to owned sieges and interrupt village raids
        // (tbg.war_response on|off|toggle|status). Battle orders: per-type formations before
        // Ready (Cavalry Skein, Ranged/HorseArcher Loose, Infantry Shield Wall), auto Ready,
        // then charge; Circle + charge on first enemy contact or after 3 kills; charge again
        // when reinforcements arrive; in a siege assault hold fire until the force is 1/3 to
        // 1/2 inside the walls, then fire at will + charge (tbg.battle_orders on|off|status).
        public static bool WarResponseEnabled = true;
        // Protect player clan, companions, spouse, children and caravan leaders from execution.
        // Toggle: tbg.protect_clan on|off|toggle|status.
        public static bool ProtectClanFromExecution = true;
        // Auto-rescue player-owned parties and caravans under attack (teleport + auto-travel).
        // Toggle: tbg.party_rescue on|off|toggle|status.
        public static bool PartyRescueEnabled = true;
        public static bool BattleOrderAutomationEnabled = true;

        // Settlement build management on visit: fill an empty build queue with the best
        // available projects and set the daily default (Train Militia unless the garrison is
        // full, then a beneficial alternative). Toggle: tbg.build_queue on|off|toggle|status.
        public static bool AutoConfigureSettlementBuildQueue = true;
    }
}
