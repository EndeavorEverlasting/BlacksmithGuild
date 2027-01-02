using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Assistive;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.Forge;
using BlacksmithGuild.MapTrade;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.GameMenus;
using TaleWorlds.CampaignSystem.GameState;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.Smithing
{
    /// <summary>
    /// Measures real blacksmithing-stamina recovery while the party waits in a town, and runs a
    /// continuous smithing loop that rests in the town wait menu (fast-forward, hourly recovery)
    /// until the earliest smith can act, then executes executable blacksmithing steps through
    /// <see cref="BlacksmithingService"/>. All waits go through the vanilla town wait menu
    /// (GameMenu.SwitchToMenu("town_wait_menus")) and return to the town menu when done.
    /// </summary>
    public static class BlacksmithingStaminaLoopService
    {
        public const string LoopCommand = "RunBlacksmithingLoopNow";
        public const string AbortLoopCommand = "AbortBlacksmithingLoopNow";
        public const string MeasureCommand = "MeasureStaminaRegenNow";
        public const string LoopReportFileName = "BlacksmithGuild_BlacksmithingLoop.json";
        public const string ProbeReportFileName = "BlacksmithGuild_StaminaRegenProbe.json";

        private const string TownMenuId = "town";
        private const string TownWaitMenuId = "town_wait_menus";
        // Game gate menu at a settlement the party cannot enter (hostile town: faction at war
        // with the player). It has no town options, so the loop leaves it and goes elsewhere.
        private const string TownOutsideMenuId = "town_outside";
        private const float ProbeMaxCampaignHours = 96f;
        private const float ProbeMaxRealSeconds = 420f;
        private const float LoopWaitMaxRealSeconds = 180f;
        private const float LoopWaitMaxCampaignHours = 48f;
        private const float LoopTravelMaxRealSeconds = 300f;
        private const double HeroReadThrottleMs = 50;
        private const int LoopMaxConsecutiveRunFailures = 3;
        // Native crash protection: the game crashed with an access violation in VCRUNTIME140.dll
        // after the loop hopped from town to town (teleport, buy, smelt, teleport) every ~2 s.
        // Resupply travel now needs real time between towns and only starts when a smith can act.
        private const double ResupplyMinTravelIntervalSeconds = 60;
        // Order travel uses the same real-time spacing between town hops as resupply.
        private const double OrderTravelMinTravelIntervalSeconds = 60;
        // Trade circuit travel (villages for hardwood and food, towns for tools, jewelry, wine,
        // oil) and named ladder forge spacing.
        private const double CircuitMinTravelIntervalSeconds = 45;
        private const double LadderForgeMinIntervalSeconds = 20;

        private enum RunMode
        {
            None,
            Probe,
            Loop
        }

        private enum LoopPhase
        {
            Idle,
            Resolve,
            TravelConsent,
            Travel,
            Resupply,
            Decide,
            Run,
            Wait,
            Done
        }

        private static RunMode _mode = RunMode.None;
        private static LoopPhase _phase = LoopPhase.Idle;
        private static string _source;
        private static string _status = "Idle";
        private static string _detail;
        private static DateTime _startedUtc;
        private static DateTime _completedUtc;

        private static List<HeroSample> _heroCache = new List<HeroSample>();
        private static DateTime _heroCacheUtc = DateTime.MinValue;

        // Probe state.
        private static DateTime _probeWaitStartUtc;
        private static float _probeStartCampaignHours;
        private static int _lastProbeHourIndex = int.MinValue;
        private static readonly List<HeroRunInfo> _probeHeroes = new List<HeroRunInfo>();
        private static readonly List<ProbeSample> _probeSamples = new List<ProbeSample>();
        private static readonly Dictionary<string, int> _lastSampleStamina = new Dictionary<string, int>(StringComparer.Ordinal);

        // Loop state.
        private static int _cycles;
        private static int _totalActions;
        private static int _runFailures;
        private static int _waitCount;
        private static string _lastRunDetail;
        private static readonly List<WaitRecord> _waits = new List<WaitRecord>();
        private static readonly List<RunRecord> _runs = new List<RunRecord>();
        private static bool _waitActive;
        private static DateTime _waitStartedUtc;
        private static float _waitStartCampaignHours;
        private static int _waitTargetHours;
        private static int _waitLockThreshold = 10;
        private static readonly Dictionary<string, int> _waitStartStamina = new Dictionary<string, int>(StringComparer.Ordinal);
        private static readonly HashSet<string> _waitRosterNames = new HashSet<string>(StringComparer.Ordinal);
        private static bool _resupplyActive;
        private static bool _orderTravelActive;
        private static bool _circuitTravelActive;
        private static DateTime _orderTravelLastUtc = DateTime.MinValue;
        private static DateTime _circuitLastTravelUtc = DateTime.MinValue;
        private static DateTime _ladderLastAttemptUtc = DateTime.MinValue;
        private static readonly HashSet<string> _resupplyVisited = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private static readonly HashSet<string> _tradePassVisited = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        private static readonly List<TownTradePassResult> _trades = new List<TownTradePassResult>();
        private static readonly List<ResupplyRecord> _resupplies = new List<ResupplyRecord>();
        private static DateTime _resupplyLastCompletedUtc = DateTime.MinValue;
        private static DateTime _resupplyIdleWriteUtc = DateTime.MinValue;
        private static Settlement _travelTarget;
        private static string _targetSettlementName;
        private static DateTime _travelStartedUtc;
        private static DateTime _lastTravelAttemptUtc = DateTime.MinValue;
        private static int _travelAttempts;
        private static bool _travelOperatorApproved;
        private static bool _travelDeferredToOperator;
        private static Settlement _autoTravelDeclinedTarget;
        private static string _autoTravelDeclinedFromSettlementId;
        private static string _buildQueueVisitSettlementId;
        private static readonly List<TravelRecord> _travels = new List<TravelRecord>();
        private static bool _operatorPaused;
        private static string _operatorPauseReason;
        private static DateTime _operatorPauseStartedUtc = DateTime.MinValue;
        private static string _operatorPauseSettlementId;
        private static string _lastPauseLogKey;

        public static string LastFailReason { get; private set; }

        public static bool IsRunning => _mode != RunMode.None;

        public static bool IsWaiting => _waitActive;

        public static string LoopReportPath => Path.Combine(BasePath.Name, LoopReportFileName);

        public static string ProbeReportPath => Path.Combine(BasePath.Name, ProbeReportFileName);

        public const string NativeConsoleToggleCommand = "tbg.blacksmithing_loop";

        /// <summary>
        /// Native developer console toggle for the whole autonomous life cycle (town
        /// traversal, trading, blacksmithing, order completion, resupply and continuation
        /// are one loop): tbg.blacksmithing_loop on | off | toggle | status. No wrapper and
        /// no agent are needed. The same toggle is on the in-game hotkeys Ctrl+Alt+J (on)
        /// and Ctrl+Alt+K (off).
        /// </summary>
        [CommandLineFunctionality.CommandLineArgumentFunction("blacksmithing_loop", "tbg")]
        public static string BlacksmithingLoopNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0
                ? "on"
                : (arguments[0] ?? string.Empty).Trim().ToLowerInvariant();
            if (action.Length == 0)
            {
                action = "on";
            }

            if (action == "status")
            {
                return "tbg.blacksmithing_loop: loop " + (IsRunning ? "running" : "stopped")
                    + ", autopilot " + (BlacksmithingAutopilotService.IsArmed ? "armed" : "disarmed")
                    + ", status " + _status
                    + ", mode " + OperatorModeService.ModeKey(OperatorModeService.Mode)
                    + ", paused " + (_operatorPaused ? "true" : "false")
                    + (string.IsNullOrEmpty(_detail) ? string.Empty : " (" + _detail + ")");
            }

            if (action == "off" || action == "stop" || action == "abort" || action == "0")
            {
                return AbortNow(NativeConsoleToggleCommand)
                    ? "tbg.blacksmithing_loop: off (loop aborted and autopilot disarmed)"
                    : "tbg.blacksmithing_loop: off failed (see the loop report)";
            }

            if (action == "on" || action == "start" || action == "1")
            {
                if (IsRunning)
                {
                    return "tbg.blacksmithing_loop: already on";
                }

                return StartLoopNow(NativeConsoleToggleCommand)
                    ? "tbg.blacksmithing_loop: on (town traversal, trading, smithing and resupply are running)"
                    : "tbg.blacksmithing_loop: on failed: " + (LastFailReason ?? "unknown");
            }

            if (action == "toggle")
            {
                if (IsRunning)
                {
                    return AbortNow(NativeConsoleToggleCommand)
                        ? "tbg.blacksmithing_loop: off (loop aborted and autopilot disarmed)"
                        : "tbg.blacksmithing_loop: off failed (see the loop report)";
                }

                return StartLoopNow(NativeConsoleToggleCommand)
                    ? "tbg.blacksmithing_loop: on (town traversal, trading, smithing and resupply are running)"
                    : "tbg.blacksmithing_loop: on failed: " + (LastFailReason ?? "unknown");
            }

            return "Usage: tbg.blacksmithing_loop [on|off|toggle|status]. Hotkeys: Ctrl+Alt+J on, Ctrl+Alt+K off.";
        }

        // ------------------------------------------------------------------
        // Command entry points
        // ------------------------------------------------------------------

        public static bool StartLoopNow(string source = LoopCommand)
        {
            LastFailReason = null;
            GameSessionState.Refresh();

            if (_mode != RunMode.None)
            {
                LastFailReason = "a stamina loop or measurement is already running";
                InGameNotice.Blocked(ModDisplay.CompactLine("Blacksmith Loop", LastFailReason));
                ForgeStatus.SetTest(LoopCommand, "BLOCKED", LastFailReason);
                return false;
            }

            if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
            {
                LastFailReason = "campaign is not ready; load a save first";
                ForgeStatus.SetTest(LoopCommand, "BLOCKED", LastFailReason);
                return false;
            }

            if (GameSessionState.IsMissionActiveForTrace())
            {
                LastFailReason = "mission active";
                ForgeStatus.SetTest(LoopCommand, "BLOCKED", LastFailReason);
                return false;
            }

            ResetLoopState();
            _mode = RunMode.Loop;
            _phase = LoopPhase.Resolve;
            _source = source;
            _status = "Running";
            _startedUtc = DateTime.UtcNow;
            _completedUtc = default(DateTime);
            _detail = "starting: resolving nearest smithy town";
            WriteLoopReport();
            ForgeStatus.SetTest(LoopCommand, "PASS");
            BlacksmithingAutopilotService.OnLoopStarted(source);
            InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "started; going to the nearest smithy town."));
            DebugLogger.Test("[TBG LOOP] start source=" + source, showInGame: false);
            return true;
        }

        public static bool AbortNow(string source = AbortLoopCommand)
        {
            // Always stop any town wait / fast-forward left behind, even if the loop already yielded
            // or finished. Abort must never leave the operator stuck in the wait screen.
            AutoTravelConsentService.CancelPending(LoopCommand, "loop aborted");
            StopSettlementWait();
            _travelOperatorApproved = false;
            _travelDeferredToOperator = false;
            BlacksmithingAutopilotService.OnManualAbort(source);
            if (_mode == RunMode.None)
            {
                if (string.Equals(_status, "Running", StringComparison.OrdinalIgnoreCase))
                {
                    _status = "Aborted";
                    _detail = "aborted by " + source;
                    _completedUtc = DateTime.UtcNow;
                    _phase = LoopPhase.Done;
                    WriteLoopReport();
                }

                InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "no loop active; town wait and fast-forward stopped."));
                ForgeStatus.SetTest(AbortLoopCommand, "PASS", "no loop active; town wait stopped");
                return true;
            }

            var was = _mode;
            if (was == RunMode.Probe)
            {
                _status = "Aborted";
                _detail = "aborted by " + source;
                _completedUtc = DateTime.UtcNow;
                _mode = RunMode.None;
                WriteProbeReport();
            }
            else
            {
                _status = "Aborted";
                _detail = "aborted by " + source;
                _completedUtc = DateTime.UtcNow;
                _mode = RunMode.None;
                _phase = LoopPhase.Done;
                WriteLoopReport();
            }

            ForgeStatus.SetTest(AbortLoopCommand, "PASS", _detail);
            InGameNotice.Blocked(ModDisplay.CompactLine("Blacksmith Loop", "aborted."));
            DebugLogger.Test("[TBG LOOP] aborted source=" + source, showInGame: false);
            return true;
        }

        public static bool StartProbeNow(string source = MeasureCommand)
        {
            LastFailReason = null;
            GameSessionState.Refresh();

            if (_mode != RunMode.None)
            {
                LastFailReason = "a stamina loop or measurement is already running";
                ForgeStatus.SetTest(MeasureCommand, "BLOCKED", LastFailReason);
                return false;
            }

            var party = MobileParty.MainParty;
            var settlement = party?.CurrentSettlement;
            if (Campaign.Current == null || Hero.MainHero == null || party == null || settlement == null || !settlement.IsTown)
            {
                LastFailReason = "be inside a town with the town menu open to measure stamina recovery";
                ForgeStatus.SetTest(MeasureCommand, "BLOCKED", LastFailReason);
                return false;
            }

            var menuId = GetCurrentMenuId();
            if (menuId != TownMenuId && menuId != TownWaitMenuId)
            {
                LastFailReason = "open the town menu first (current menu=" + (menuId ?? "none") + ")";
                ForgeStatus.SetTest(MeasureCommand, "BLOCKED", LastFailReason);
                return false;
            }

            var heroes = ReadHeroes(force: true);
            if (heroes.Count == 0)
            {
                LastFailReason = "no party hero stamina available";
                ForgeStatus.SetTest(MeasureCommand, "BLOCKED", LastFailReason);
                return false;
            }

            ResetProbeState();
            _mode = RunMode.Probe;
            _source = source;
            _status = "Running";
            _startedUtc = DateTime.UtcNow;
            _detail = "measuring stamina recovery while waiting in " + SafeSettlementName(settlement);

            if (menuId == TownMenuId)
            {
                if (!TryStartTownWait(out var startDetail))
                {
                    _mode = RunMode.None;
                    _status = "Blocked";
                    LastFailReason = "cannot start town wait: " + startDetail;
                    ForgeStatus.SetTest(MeasureCommand, "BLOCKED", LastFailReason);
                    return false;
                }
            }
            else
            {
                _waitActive = true;
                _waitStartedUtc = DateTime.UtcNow;
                _waitStartCampaignHours = ReadCampaignHours();
            }

            _probeWaitStartUtc = DateTime.UtcNow;
            _probeStartCampaignHours = ReadCampaignHours();
            foreach (var hero in heroes)
            {
                _probeHeroes.Add(new HeroRunInfo
                {
                    Name = hero.Name,
                    IsMainHero = hero.IsMainHero,
                    CraftingSkill = hero.CraftingSkill,
                    MaxStamina = hero.MaxStamina,
                    StaminaStart = hero.Stamina,
                    StaminaKnown = hero.StaminaKnown,
                    DoubleRefresh = hero.DoubleRefresh,
                    StaminaPerkOwned = hero.StaminaPerkOwned,
                    StaminaPerkBonus = hero.StaminaPerkBonus,
                    NativeHourlyRate = hero.NativeHourlyRate,
                    BaseHourlyRate = hero.BaseHourlyRate,
                    FormulaHourlyRate = hero.FormulaHourlyRate,
                    FullObservedHours = hero.StaminaKnown && hero.Stamina >= hero.MaxStamina ? 0f : -1f,
                    FullObservedRealSeconds = hero.StaminaKnown && hero.Stamina >= hero.MaxStamina ? 0f : -1f,
                    FullObservedUtc = hero.StaminaKnown && hero.Stamina >= hero.MaxStamina ? DateTime.UtcNow.ToString("o") : null
                });
            }

            RecordProbeSample(heroes, _probeStartCampaignHours, 0f, DateTime.UtcNow);
            WriteProbeReport();
            ForgeStatus.SetTest(MeasureCommand, "PASS");
            InGameNotice.Info(ModDisplay.CompactLine("Stamina Probe", "measuring hourly recovery while waiting in " + SafeSettlementName(settlement) + "."));
            DebugLogger.Test("[TBG PROBE] start source=" + source + " heroes=" + heroes.Count, showInGame: false);
            return true;
        }

        // ------------------------------------------------------------------
        // Tick driver (called every frame while a campaign is active)
        // ------------------------------------------------------------------

        public static void OnRealtimeTick()
        {
            if (_mode == RunMode.None)
            {
                return;
            }

            try
            {
                if (Campaign.Current == null)
                {
                    if (_mode == RunMode.Probe)
                    {
                        FinishProbe("Blocked", "campaign unavailable");
                    }
                    else
                    {
                        FinishLoop("Blocked", "campaign unavailable");
                    }

                    return;
                }

                var now = DateTime.UtcNow;
                if (_mode == RunMode.Probe)
                {
                    TickProbe(now);
                }
                else
                {
                    TickLoop(now);
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG LOOP] tick exception: " + ex, showInGame: false);
                if (_mode == RunMode.Probe)
                {
                    FinishProbe("Blocked", "exception: " + ex.Message);
                }
                else
                {
                    FinishLoop("Blocked", "exception: " + ex.Message);
                }
            }
        }

        private static void TickProbe(DateTime now)
        {
            var heroes = ReadHeroes(force: false);
            if (heroes.Count == 0)
            {
                FinishProbe("Blocked", "no party hero stamina available");
                return;
            }

            if (!EnsureWaitRunning(out var waitDetail))
            {
                FinishProbe("Blocked", "wait interrupted: " + waitDetail);
                return;
            }

            var hours = ReadCampaignHours();
            var realSeconds = (float)(now - _probeWaitStartUtc).TotalSeconds;
            var hourIndex = (int)Math.Floor(hours - _probeStartCampaignHours);
            var staminaChanged = StaminaChanged(heroes);
            if (hourIndex != _lastProbeHourIndex || staminaChanged)
            {
                RecordProbeSample(heroes, hours, realSeconds, now);
                WriteProbeReport();
            }

            var allFull = true;
            foreach (var hero in heroes)
            {
                if (hero.StaminaKnown && hero.Stamina < hero.MaxStamina)
                {
                    allFull = false;
                    break;
                }
            }

            if (allFull)
            {
                var elapsedHours = hours - _probeStartCampaignHours;
                FinishProbe(
                    "Complete",
                    $"all party smiths at 100%: hours={elapsedHours.ToString("0.##", CultureInfo.InvariantCulture)} realSeconds={realSeconds.ToString("0.##", CultureInfo.InvariantCulture)}");
                return;
            }

            if (realSeconds > ProbeMaxRealSeconds || (hours - _probeStartCampaignHours) > ProbeMaxCampaignHours)
            {
                FinishProbe(
                    "Timeout",
                    $"realSeconds={realSeconds.ToString("0.##", CultureInfo.InvariantCulture)} campaignHours={(hours - _probeStartCampaignHours).ToString("0.##", CultureInfo.InvariantCulture)}");
            }
        }

        private static void TickLoop(DateTime now)
        {
            var presence = OperatorModeService.GetSnapshot();
            if (_phase == LoopPhase.TravelConsent)
            {
                TickLoopTravelConsent(now, presence);
                return;
            }

            if (presence.OperatorInputActive)
            {
                PauseLoopForOperator("operator input active; paused and waiting for idle");
                return;
            }

            if (presence.OperatorDrivenTravel && !_travelOperatorApproved)
            {
                var tandemParty = MobileParty.MainParty;
                var tandemMenu = GetCurrentMenuId();
                var tandemSettlement = tandemParty?.CurrentSettlement;
                if (tandemParty == null || tandemSettlement == null)
                {
                    PauseLoopForOperator("tandem mode: traveling with operator; waiting for next town");
                    return;
                }

                if (string.Equals(tandemMenu, TownOutsideMenuId, StringComparison.Ordinal))
                {
                    PauseLoopForOperator("tandem mode: hostile town gate; waiting for operator");
                    return;
                }

                if (tandemSettlement.IsTown && string.Equals(tandemMenu, TownWaitMenuId, StringComparison.Ordinal))
                {
                    PauseLoopForOperator("tandem mode: operator opened the town wait menu; paused until idle");
                    return;
                }

                if (!IsLegalLoopSurface(out var tandemSurfaceReason))
                {
                    PauseLoopForOperator("tandem mode: " + (tandemSurfaceReason ?? "unsafe surface") + "; paused until idle");
                    return;
                }

                if (_phase == LoopPhase.Wait)
                {
                    TickTandemWait(now);
                    return;
                }
            }

            if (_operatorPaused)
            {
                if (!CanResumeFromOperatorPause(out var resumeBlock))
                {
                    if (!string.Equals(_operatorPauseReason, resumeBlock, StringComparison.Ordinal))
                    {
                        PauseLoopForOperator(resumeBlock);
                    }

                    return;
                }

                ResumeLoopAfterOperator();
            }

            switch (_phase)
            {
                case LoopPhase.Resolve:
                    TickLoopResolve(now);
                    break;
                case LoopPhase.Travel:
                    TickLoopTravel(now);
                    break;
                case LoopPhase.Resupply:
                    TickLoopResupply(now);
                    break;
                case LoopPhase.Decide:
                    TickLoopDecide(now);
                    break;
                case LoopPhase.Run:
                    TickLoopRun(now);
                    break;
                case LoopPhase.Wait:
                    TickLoopWait(now);
                    break;
                default:
                    FinishLoop("Blocked", "unexpected loop phase " + _phase);
                    break;
            }
        }

        private static bool IsLegalLoopSurface(out string reason)
        {
            reason = null;
            if (Campaign.Current == null)
            {
                reason = "campaign unavailable";
                return false;
            }

            if (GameSessionState.IsMissionActiveForTrace())
            {
                reason = "mission active";
                return false;
            }

            var party = MobileParty.MainParty;
            if (party == null)
            {
                reason = "main party unavailable";
                return false;
            }

            var settlement = party.CurrentSettlement;
            var menuId = GetCurrentMenuId();
            if (settlement != null)
            {
                if (string.Equals(menuId, TownWaitMenuId, StringComparison.Ordinal))
                {
                    return true;
                }

                if (settlement.IsTown && string.Equals(menuId, TownMenuId, StringComparison.Ordinal))
                {
                    return true;
                }

                if (settlement.IsVillage && string.Equals(menuId, "village", StringComparison.Ordinal))
                {
                    return true;
                }

                if (settlement.IsVillage && TownTargetGuard.IsLootedVillageMenu(menuId))
                {
                    return true;
                }

                if (string.Equals(menuId, TownOutsideMenuId, StringComparison.Ordinal))
                {
                    return true;
                }

                reason = "operator screen '" + (menuId ?? "interior") + "' at " + SafeSettlementName(settlement);
                return false;
            }

            if (TownTargetGuard.IsSiegeArrivalMenu(menuId))
            {
                return true;
            }

            if (GameSessionState.IsMapMenuOpen)
            {
                reason = "operator opened the map menu '" + (menuId ?? "unknown") + "'";
                return false;
            }

            return true;
        }

        private static void PauseLoopForOperator(string reason)
        {
            if (string.IsNullOrEmpty(reason))
            {
                reason = "operator interaction";
            }

            if (_operatorPaused && string.Equals(_operatorPauseReason, reason, StringComparison.Ordinal))
            {
                return;
            }

            var firstPause = !_operatorPaused;
            _operatorPaused = true;
            _operatorPauseReason = reason;
            if (firstPause || _operatorPauseStartedUtc == DateTime.MinValue)
            {
                _operatorPauseStartedUtc = DateTime.UtcNow;
            }

            _status = "Paused";
            _detail = reason;
            try
            {
                if (Campaign.Current != null)
                {
                    var ownsAutomationClock = _travelOperatorApproved
                        || _waitActive
                        || _resupplyActive
                        || _orderTravelActive
                        || _circuitTravelActive
                        || AutoTravelService.HasActiveRoute
                        || _phase == LoopPhase.Travel
                        || _phase == LoopPhase.Wait
                        || string.Equals(GetCurrentMenuId(), TownWaitMenuId, StringComparison.Ordinal)
                        || (OperatorModeService.Mode == LifecycleMode.AutoTraverse && OperatorModeService.IsOperatorInputActive());
                    if (ownsAutomationClock)
                    {
                        CampaignClockResumeHelper.PauseAutomationClockForOperator(
                            "BlacksmithingStaminaLoopService.PauseLoopForOperator",
                            includePlay: true);
                    }
                }
            }
            catch
            {
            }

            if (firstPause || !string.Equals(_lastPauseLogKey, reason, StringComparison.Ordinal))
            {
                _lastPauseLogKey = reason;
                DebugLogger.Test(
                    "[TBG LOOP] paused mode=" + OperatorModeService.ModeKey(OperatorModeService.Mode) + ": " + reason,
                    showInGame: false);
                WriteLoopReport();
            }
        }

        private static bool CanResumeFromOperatorPause(out string blockReason)
        {
            blockReason = null;
            var presence = OperatorModeService.GetSnapshot();
            if (presence.OperatorInputActive)
            {
                blockReason = "operator input active; paused and waiting for idle";
                return false;
            }

            if (!IsLegalLoopSurface(out var surfaceReason))
            {
                blockReason = surfaceReason ?? "unsafe surface";
                return false;
            }

            if (_autoTravelDeclinedTarget != null)
            {
                var declinedParty = MobileParty.MainParty;
                var declinedSettlement = declinedParty?.CurrentSettlement;
                var declinedSettlementId = declinedSettlement?.StringId;
                if (declinedSettlement == null
                    || string.Equals(declinedSettlementId, _autoTravelDeclinedFromSettlementId, StringComparison.OrdinalIgnoreCase))
                {
                    blockReason = "auto-travel declined; traverse the map naturally; waiting for the next settlement";
                    return false;
                }

                _autoTravelDeclinedTarget = null;
                _autoTravelDeclinedFromSettlementId = null;
                _phase = LoopPhase.Resolve;
            }

            if (presence.OperatorDrivenTravel && !_travelOperatorApproved)
            {
                var party = MobileParty.MainParty;
                if (party == null || party.CurrentSettlement == null)
                {
                    blockReason = "operator-driven travel: waiting for next town";
                    return false;
                }
            }

            return true;
        }

        private static void ResumeLoopAfterOperator()
        {
            var wasPaused = _operatorPaused;
            _operatorPaused = false;
            _operatorPauseReason = null;
            _operatorPauseStartedUtc = DateTime.MinValue;
            _lastPauseLogKey = null;
            _status = "Running";
            if (wasPaused && _phase == LoopPhase.Wait
                && !string.Equals(GetCurrentMenuId(), TownWaitMenuId, StringComparison.Ordinal))
            {
                _phase = LoopPhase.Decide;
            }

            _detail = "resumed after operator idle (" + OperatorModeService.ModeKey(OperatorModeService.Mode) + ")";
            DebugLogger.Test("[TBG LOOP] resumed: " + _detail, showInGame: false);
            WriteLoopReport();
        }

        private static void TickTandemWait(DateTime now)
        {
            var party = MobileParty.MainParty;
            var settlement = party?.CurrentSettlement;
            if (party == null || settlement == null)
            {
                PauseLoopForOperator("tandem mode: traveling with operator; waiting for next town");
                return;
            }

            var key = settlement.StringId ?? SafeSettlementName(settlement);
            if (_operatorPauseSettlementId != null
                && !string.Equals(_operatorPauseSettlementId, key, StringComparison.OrdinalIgnoreCase))
            {
                _phase = LoopPhase.Resolve;
                _operatorPauseSettlementId = null;
                ResumeLoopAfterOperator();
                return;
            }

            if (_operatorPauseSettlementId == null)
            {
                _operatorPauseSettlementId = key;
            }

            var heroes = ReadHeroes(force: false);
            foreach (var hero in heroes)
            {
                if (hero.StaminaKnown && hero.Stamina >= _waitLockThreshold)
                {
                    _phase = LoopPhase.Decide;
                    _operatorPauseSettlementId = null;
                    ResumeLoopAfterOperator();
                    return;
                }
            }

            PauseLoopForOperator("tandem mode: waiting for operator to travel or rest");
        }

        private static void TickLoopResolve(DateTime now)
        {
            var party = MobileParty.MainParty;
            if (party == null)
            {
                FinishLoop("Blocked", "main party unavailable");
                return;
            }

            var tandemMode = OperatorModeService.IsOperatorDrivenTravel();
            var settlement = party.CurrentSettlement;
            if (settlement != null)
            {
                var menuId = GetCurrentMenuId();
                if (string.Equals(menuId, TownWaitMenuId, StringComparison.Ordinal))
                {
                    if (tandemMode)
                    {
                        PauseLoopForOperator("tandem mode: operator opened the town wait menu; paused until idle");
                        return;
                    }

                    _phase = LoopPhase.Wait;
                    return;
                }
                // Trade circuit village stop: buy hardwood and missing food varieties, then
                // leave the village and continue. This is the game's village arrival menu.
                if (settlement.IsVillage && string.Equals(menuId, "village", StringComparison.Ordinal))
                {
                    if (tandemMode)
                    {
                        PauseLoopForOperator("tandem mode: village visit is operator-driven; waiting for next town");
                        return;
                    }

                    _circuitTravelActive = false;
                    try
                    {
                        KingdomTradeCircuitService.TryHandleStop(settlement, out var villageDetail);
                        DebugLogger.Test("[TBG LOOP] village stop " + SafeSettlementName(settlement) + ": " + (villageDetail ?? "handled"), showInGame: false);
                    }
                    catch (Exception ex)
                    {
                        DebugLogger.Test("[TBG LOOP] village stop failed: " + ex.Message, showInGame: false);
                    }

                    try
                    {
                        var leaveSteps = new List<AssistiveTravelStep>();
                        SettlementLeaveHelper.TryLeaveTown(leaveSteps, out _, out _, out _);
                        GameSessionState.Refresh();
                    }
                    catch
                    {
                    }

                    _phase = LoopPhase.Resolve;
                    _detail = "traded at village " + SafeSettlementName(settlement);
                    WriteLoopReport();
                    return;
                }

                // Looted-village arrival menu: no market options exist here. Leave with the
                // native leave option and travel to a friendly town instead of stalling.
                if (TownTargetGuard.IsLootedVillageMenu(menuId))
                {
                    if (tandemMode)
                    {
                        PauseLoopForOperator("tandem mode: looted village menu; paused until operator");
                        return;
                    }

                    if (!LeaveLootedVillageMenuInLoop())
                    {
                        return;
                    }

                    _circuitTravelActive = false;
                    var friendlyTown = FindNearestTown(party);
                    if (friendlyTown == null)
                    {
                        FinishLoop(
                            "Blocked",
                            "left the looted village menu at " + SafeSettlementName(settlement) + ": no friendly town with a smithy was found");
                        return;
                    }

                    if (!TryStartTravelToTown(friendlyTown, now, out var lootedTravelDetail))
                    {
                        if (_travelDeferredToOperator)
                        {
                            return;
                        }

                        FinishLoop("Blocked", lootedTravelDetail ?? "travel start failed");
                        return;
                    }

                    _phase = LoopPhase.Travel;
                    _detail = "left the looted village menu at " + SafeSettlementName(settlement)
                        + "; traveling to nearest friendly smithy town " + _targetSettlementName;
                    WriteLoopReport();
                    InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "left the looted village " + SafeSettlementName(settlement) + "; heading to " + _targetSettlementName + "."));
                    DebugLogger.Test("[TBG LOOP] looted village travel from " + SafeSettlementName(settlement) + " to " + _targetSettlementName + " detail=" + lootedTravelDetail, showInGame: false);
                    return;
                }

                if (menuId == TownMenuId && settlement.IsTown)
                {
                    var arrivedForCircuit = _circuitTravelActive;
                    _circuitTravelActive = false;
                    if (arrivedForCircuit)
                    {
                        _resupplyActive = false;
                        try
                        {
                            KingdomTradeCircuitService.TryHandleStop(settlement, out var townCircuitDetail);
                            DebugLogger.Test("[TBG LOOP] circuit town stop " + SafeSettlementName(settlement) + ": " + (townCircuitDetail ?? "handled"), showInGame: false);
                        }
                        catch (Exception ex)
                        {
                            DebugLogger.Test("[TBG LOOP] circuit town stop failed: " + ex.Message, showInGame: false);
                        }

                        _phase = LoopPhase.Decide;
                        _detail = "traded at circuit town " + SafeSettlementName(settlement);
                        WriteLoopReport();
                        return;
                    }

                    // Settlement build management on visit: fill an empty build queue and set
                    // the daily default once per town visit (deterministic, owned towns only).
                    if (!string.Equals(_buildQueueVisitSettlementId, settlement.StringId, StringComparison.Ordinal))
                    {
                        _buildQueueVisitSettlementId = settlement.StringId;
                        try
                        {
                            SettlementBuildQueueService.TryConfigureOnVisit(settlement, "blacksmithing-loop", out _);
                        }
                        catch (Exception ex)
                        {
                            DebugLogger.Test("[TBG LOOP] build queue visit failed: " + ex.Message, showInGame: false);
                        }
                    }

                    // Resupply travel buys smeltables on arrival; order travel and ordinary
                    // arrivals go straight to Decide (the order completion hook runs there).
                    var arrivedForOrder = _orderTravelActive;
                    _orderTravelActive = false;
                    if (arrivedForOrder)
                    {
                        _resupplyActive = false;
                        _phase = LoopPhase.Decide;
                        _detail = "arrived at " + SafeSettlementName(settlement) + " to complete the dagger order";
                        WriteLoopReport();
                        return;
                    }

                    _phase = _resupplyActive ? LoopPhase.Resupply : LoopPhase.Decide;
                    return;
                }

                // Hostile-town gate menu: the game opens "town_outside" when the party arrives
                // at a settlement whose faction is at war with the player (approach, disguise,
                // besiege, leave; no town options). That is the game's arrival screen, not an
                // operator screen. Leave the gate and go to a friendly town.
                if (string.Equals(menuId, TownOutsideMenuId, StringComparison.Ordinal))
                {
                    if (tandemMode)
                    {
                        PauseLoopForOperator("tandem mode: hostile town gate; waiting for operator");
                        return;
                    }

                    var friendly = FindNearestTown(party);
                    if (friendly == null)
                    {
                        FinishLoop(
                            "Blocked",
                            "stuck at the gate of " + SafeSettlementName(settlement) + ": no friendly town with a smithy was found");
                        return;
                    }

                    if (!TryStartTravelToTown(friendly, now, out var gateTravelDetail))
                    {
                        if (_travelDeferredToOperator)
                        {
                            return;
                        }

                        FinishLoop("Blocked", gateTravelDetail ?? "travel start failed");
                        return;
                    }

                    _phase = LoopPhase.Travel;
                    _detail = "left the gate of " + SafeSettlementName(settlement)
                        + (HostileSettlementGuard.IsHostileToPlayer(settlement) ? " (hostile town)" : string.Empty)
                        + "; traveling to nearest friendly smithy town " + _targetSettlementName;
                    WriteLoopReport();
                    InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "leaving the gate of " + SafeSettlementName(settlement) + "; heading to " + _targetSettlementName + "."));
                    DebugLogger.Test("[TBG LOOP] gate travel from " + SafeSettlementName(settlement) + " to " + _targetSettlementName + " detail=" + gateTravelDetail, showInGame: false);
                    return;
                }

                // The operator is in a town service (smithy, tavern, arena, character screen) or a
                // non-town settlement. Never switch, close, or leave the operator's screen: pause
                // the loop and wait for idle and a safe surface.
                PauseLoopForOperator(
                    "operator screen '" + (menuId ?? "interior") + "' at " + SafeSettlementName(settlement) + "; paused until idle");
                return;
            }

            var openMenuId = GetCurrentMenuId();
            if (TownTargetGuard.IsSiegeArrivalMenu(openMenuId))
            {
                // The game's siege arrival menu (join_siege_event) is not an operator screen:
                // the party stands at a besieged town. Leave it with the native leave option
                // ("Don't get involved.") and pick a non-besieged town on the next tick.
                if (LeaveSiegeArrivalMenuInLoop())
                {
                    _phase = LoopPhase.Resolve;
                    _detail = "left the siege arrival menu '" + openMenuId + "'; selecting a non-besieged town";
                    WriteLoopReport();
                }

                return;
            }

            if (GameSessionState.IsMapMenuOpen)
            {
                PauseLoopForOperator("operator opened the map menu '" + (openMenuId ?? "unknown") + "'; paused until idle");
                return;
            }

            if (tandemMode)
            {
                PauseLoopForOperator("tandem mode: traveling with operator; waiting for next town");
                return;
            }

            var target = FindNearestTown(party);
            if (target == null)
            {
                FinishLoop("Blocked", "no town with a smithy was found");
                return;
            }

            if (!TryStartTravelToTown(target, now, out var travelDetail))
            {
                if (_travelDeferredToOperator)
                {
                    return;
                }

                FinishLoop("Blocked", travelDetail ?? "travel start failed");
                return;
            }

            _phase = LoopPhase.Travel;
            _detail = "traveling to nearest smithy town " + _targetSettlementName;
            WriteLoopReport();
            InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "heading to nearest smithy town " + _targetSettlementName + "."));
            DebugLogger.Test("[TBG LOOP] travel to " + _targetSettlementName + " detail=" + travelDetail, showInGame: false);
        }

        /// <summary>
        /// Leaves the siege arrival menu (join_siege_event) in code with the native leave
        /// option. Never leaves any other map menu: those belong to the operator.
        /// </summary>
        private static bool LeaveSiegeArrivalMenuInLoop()
        {
            if (!TownTargetGuard.TryDismissSiegeArrivalMenu(out var dismissDetail))
            {
                FinishLoop("Blocked", "cannot leave the siege arrival menu: " + (dismissDetail ?? "no leave option"));
                return false;
            }

            GameSessionState.Refresh();
            DebugLogger.Test("[TBG LOOP] left siege arrival menu: " + dismissDetail, showInGame: false);
            InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "left the siege arrival menu; heading to a non-besieged town."));
            return true;
        }

        private static bool LeaveLootedVillageMenuInLoop()
        {
            if (!TownTargetGuard.TryDismissLootedVillageMenu(out var dismissDetail))
            {
                FinishLoop("Blocked", "cannot leave the looted village menu: " + (dismissDetail ?? "no leave option"));
                return false;
            }

            GameSessionState.Refresh();
            DebugLogger.Test("[TBG LOOP] left looted village menu: " + dismissDetail, showInGame: false);
            return true;
        }

        private static bool TryStartTravelToTown(Settlement target, DateTime now, out string detail)
        {
            detail = null;
            _travelDeferredToOperator = false;
            if (target == null)
            {
                detail = "no travel target";
                return false;
            }

            if (TownTargetGuard.IsLootedOrRaided(target))
            {
                detail = "travel target " + SafeSettlementName(target) + " is looted or raided";
                return false;
            }

            // Leave the current settlement menu first when the loop is inside a town, so the
            // party position is clean before native map travel.
            var party = MobileParty.MainParty;
            if (party != null && party.CurrentSettlement != null)
            {
                GameSessionState.Refresh();
                var steps = new List<AssistiveTravelStep>();
                if (!SettlementLeaveHelper.TryLeaveTown(steps, out _, out var left, out var leaveReason)
                    || !left)
                {
                    if (GameSessionState.IsMapMenuOpen)
                    {
                        detail = "cannot leave " + SafeSettlementName(party.CurrentSettlement) + " before travel: " + (leaveReason ?? "leave failed");
                        return false;
                    }
                }

                try
                {
                    GameSessionState.Refresh();
                }
                catch
                {
                }
            }

            _travelTarget = target;
            _targetSettlementName = SafeSettlementName(target);
            GranularActivityService.RouteStep(
                "next_destination",
                "next destination: " + (target.IsVillage ? "village " : target.IsTown ? "town " : "settlement ")
                    + _targetSettlementName + " source=" + (_source ?? "loop"),
                _targetSettlementName,
                target.IsVillage ? "village" : (target.IsTown ? "town" : "settlement"),
                _source);

            if (_autoTravelDeclinedTarget != null
                && ReferenceEquals(_autoTravelDeclinedTarget, target)
                && SameSettlementId(party?.CurrentSettlement?.StringId, _autoTravelDeclinedFromSettlementId))
            {
                EnterNaturalTravelWait(target, "auto-travel declined earlier");
                return false;
            }

            // Natural map traversal is the default. Any loop auto-travel trip asks the operator
            // in the center trait-style inquiry first, and only runs when the setting is on
            // (default off) and the operator answers yes. No teleport is used.
            var decision = AutoTravelConsentService.RequestAutoTravel(target, LoopCommand, criticalEmergency: false, out var consentDetail);
            if (decision == AutoTravelConsentDecision.AwaitingOperator)
            {
                _phase = LoopPhase.TravelConsent;
                _travelDeferredToOperator = true;
                _detail = "waiting for operator auto-travel choice for " + _targetSettlementName + ": "
                    + (consentDetail ?? "center prompt");
                WriteLoopReport();
                DebugLogger.Test("[TBG LOOP] travel to " + _targetSettlementName + " awaiting operator choice: " + consentDetail, showInGame: false);
                return false;
            }

            if (decision != AutoTravelConsentDecision.Approved)
            {
                EnterNaturalTravelWait(target, decision == AutoTravelConsentDecision.Disabled
                    ? "auto-travel setting is off"
                    : "operator declined auto-travel");
                return false;
            }

            return TryStartMapAutoTravel(target, now, out detail);
        }

        private static bool SameSettlementId(string left, string right)
        {
            if (string.IsNullOrEmpty(left) && string.IsNullOrEmpty(right))
            {
                return true;
            }

            return string.Equals(left, right, StringComparison.OrdinalIgnoreCase);
        }

        private static void EnterNaturalTravelWait(Settlement target, string reason)
        {
            _autoTravelDeclinedTarget = target;
            _autoTravelDeclinedFromSettlementId = MobileParty.MainParty?.CurrentSettlement?.StringId;
            _travelTarget = null;
            _travelDeferredToOperator = true;
            _travelOperatorApproved = false;
            _resupplyActive = false;
            _orderTravelActive = false;
            _circuitTravelActive = false;
            _phase = LoopPhase.Resolve;
            PauseLoopForOperator("auto-travel to " + SafeSettlementName(target) + " skipped (" + reason
                + "); traverse the map naturally; waiting for the next settlement");
            DebugLogger.Test("[TBG LOOP] auto-travel skipped for " + SafeSettlementName(target) + ": " + reason, showInGame: false);
        }

        private static bool TryStartMapAutoTravel(Settlement target, DateTime now, out string detail)
        {
            detail = null;
            if (!AutoTravelService.TryStartTravelToSettlement(target, LoopCommand, out detail, null, operatorApproved: true))
            {
                detail = "travel to " + SafeSettlementName(target) + " failed: "
                    + (detail ?? AutoTravelService.LastFailReason ?? "unknown");
                return false;
            }

            _travelTarget = target;
            _targetSettlementName = SafeSettlementName(target);
            _travelOperatorApproved = true;
            _travelDeferredToOperator = false;
            _autoTravelDeclinedTarget = null;
            _autoTravelDeclinedFromSettlementId = null;
            _travelStartedUtc = now;
            _lastTravelAttemptUtc = now;
            _travelAttempts++;
            var approvedDetail = "operator-approved native map travel: " + detail;
            _travels.Add(new TravelRecord
            {
                AtUtc = now.ToString("o"),
                Target = _targetSettlementName,
                Method = "auto_travel",
                Detail = approvedDetail
            });
            CampaignClockResumeHelper.EnsureClockRunning(LoopCommand);
            try
            {
                Campaign.Current.TimeControlMode = CampaignTimeControlMode.UnstoppableFastForward;
            }
            catch
            {
            }

            DebugLogger.Test("[TBG LOOP] operator-approved auto-travel to " + _targetSettlementName + " detail=" + approvedDetail, showInGame: false);
            return true;
        }

        private static void TickLoopTravelConsent(DateTime now, OperatorPresenceSnapshot presence)
        {
            // Let the operator answer the center prompt without another automation action.
            if (presence.OperatorInputActive)
            {
                return;
            }

            if (_travelTarget == null)
            {
                _phase = LoopPhase.Resolve;
                return;
            }

            var decision = AutoTravelConsentService.RequestAutoTravel(_travelTarget, LoopCommand, criticalEmergency: false, out var consentDetail);
            if (decision == AutoTravelConsentDecision.AwaitingOperator)
            {
                var waiting = "waiting for operator auto-travel choice for " + _targetSettlementName + ": "
                    + (consentDetail ?? "center prompt");
                if (!string.Equals(_detail, waiting, StringComparison.Ordinal))
                {
                    _detail = waiting;
                    WriteLoopReport();
                }

                return;
            }

            if (decision == AutoTravelConsentDecision.Approved)
            {
                if (!TryStartMapAutoTravel(_travelTarget, now, out var detail))
                {
                    FinishLoop("Blocked", detail ?? "auto-travel start failed");
                    return;
                }

                _phase = LoopPhase.Travel;
                _detail = "operator approved auto-travel to " + _targetSettlementName + "; traveling on the map";
                WriteLoopReport();
                InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "auto-travel approved; traveling to " + _targetSettlementName + "."));
                DebugLogger.Test("[TBG LOOP] travel consent approved for " + _targetSettlementName, showInGame: false);
                return;
            }

            EnterNaturalTravelWait(_travelTarget, decision == AutoTravelConsentDecision.Disabled
                ? "auto-travel setting is off"
                : "operator declined auto-travel");
        }

        private static void TickLoopTravel(DateTime now)
        {
            if (OperatorModeService.IsOperatorDrivenTravel() && !_travelOperatorApproved)
            {
                PauseLoopForOperator("operator-driven travel: waiting for next town");
                return;
            }

            var party = MobileParty.MainParty;
            if (party == null)
            {
                FinishLoop("Blocked", "main party unavailable");
                return;
            }

            var settlement = party.CurrentSettlement;
            if (settlement != null)
            {
                _travelOperatorApproved = false;
                _phase = LoopPhase.Resolve;
                _detail = "arrived at " + SafeSettlementName(settlement);
                WriteLoopReport();
                return;
            }

            var travelMenuId = GetCurrentMenuId();
            if (TownTargetGuard.IsSiegeArrivalMenu(travelMenuId))
            {
                if (LeaveSiegeArrivalMenuInLoop())
                {
                    _travelOperatorApproved = false;
                    _travelTarget = null;
                    _phase = LoopPhase.Resolve;
                    _detail = "left the siege arrival menu '" + travelMenuId + "' during travel; selecting a non-besieged town";
                    WriteLoopReport();
                }

                return;
            }

            if (GameSessionState.IsMapMenuOpen)
            {
                PauseLoopForOperator("operator opened the map menu '" + (travelMenuId ?? "unknown") + "'; paused until idle");
                return;
            }

            if (_travelTarget == null)
            {
                _phase = LoopPhase.Resolve;
                return;
            }

            if ((now - _travelStartedUtc).TotalSeconds > LoopTravelMaxRealSeconds)
            {
                _travelOperatorApproved = false;
                FinishLoop("Blocked", "travel to " + _targetSettlementName + " timed out");
                return;
            }

            if (!AutoTravelService.HasActiveRoute || AutoTravelService.ActiveRouteDestination != _travelTarget)
            {
                if ((now - _lastTravelAttemptUtc).TotalMilliseconds < 1500)
                {
                    return;
                }

                if (!TryStartMapAutoTravel(_travelTarget, now, out var detail))
                {
                    var reason = detail ?? "travel retry failed";
                    if (reason.IndexOf("hostile", StringComparison.OrdinalIgnoreCase) >= 0
                        || reason.IndexOf("blocked", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        _travelOperatorApproved = false;
                        FinishLoop("Blocked", reason);
                        return;
                    }

                    _detail = "travel retry " + _travelAttempts + ": " + reason;
                    _lastTravelAttemptUtc = now;
                    WriteLoopReport();
                    return;
                }
            }

            if (Campaign.Current.TimeControlMode == CampaignTimeControlMode.Stop)
            {
                CampaignClockResumeHelper.EnsureClockRunning(LoopCommand);
            }

            if (Campaign.Current.TimeControlMode == CampaignTimeControlMode.StoppablePlay
                || Campaign.Current.TimeControlMode == CampaignTimeControlMode.UnstoppablePlay)
            {
                try
                {
                    Campaign.Current.TimeControlMode = CampaignTimeControlMode.UnstoppableFastForward;
                }
                catch
                {
                }
            }
        }

        private static bool IsExecutableStep(BlacksmithingStep step)
        {
            return step != null
                && step.ExecutionSupported
                && !(step.Tab == SmithingTab.Smelt && BlacksmithingService.IsSmeltTargetSkipped(step.TargetItemId));
        }

        private static void TickLoopDecide(DateTime now)
        {
            var config = BlacksmithingConfig.Load(Path.Combine(BasePath.Name, BlacksmithingConfig.ConfigFileName));
            var state = BlacksmithingStateBuilder.Build(config, out var stateDetail);
            if (state.Heroes.Count == 0)
            {
                FinishLoop("Blocked", stateDetail ?? "no party hero stamina available");
                return;
            }

            var policy = state.Policy ?? new BlacksmithingPolicy();
            _waitLockThreshold = policy.StaminaLockThreshold;
            var tandemMode = OperatorModeService.IsOperatorDrivenTravel();
            var plan = BlacksmithingAlgorithm.Plan(state, executableOnly: true);
            var canAct = state.Heroes.Any(h => h.StaminaKnown && policy.CanSpend(h.Stamina));
            var hasStep = plan.Steps.Any(IsExecutableStep);

            // Trading lifecycle in the town traversal: on each town visit sell trade goods
            // only at the native red (HighProfit) price; non-red goods are never sold.
            RunTownTradePassForVisit();

            // Order lifecycle in code: pick up an available gang leader Special Weapon Order in
            // the visited town, then complete its dagger orders automatically.
            if (canAct && BlacksmithGuild.Forge.CraftingOrderService.TryAcceptSpecialWeaponOrderInTown(_source, out var acceptedOrderDetail))
            {
                _detail = "accepted special weapon order: " + acceptedOrderDetail;
                WriteLoopReport();
                DebugLogger.Test("[TBG LOOP] decide order accept: " + acceptedOrderDetail, showInGame: false);
                return;
            }

            // Order lifecycle in code: complete a satisfiable dagger order in its town here in
            // the loop. No separate agentic complete-order step is needed between cycles.
            if (canAct && BlacksmithGuild.Forge.CraftingOrderService.TryRunLoopOrderCompletion(_source, out var loopOrderDetail))
            {
                _detail = "loop order completion: " + loopOrderDetail;
                WriteLoopReport();
                DebugLogger.Test("[TBG LOOP] decide order completion: " + loopOrderDetail, showInGame: false);
                return;
            }

            // Order lifecycle in code: when a satisfiable dagger order is in another friendly
            // town, travel there (same 60 s cooldown as resupply) and complete it on arrival.
            if (!tandemMode && canAct && OrderTravelCooldownElapsed(now))
            {
                Settlement loopOrderTown = null;
                try
                {
                    loopOrderTown = BlacksmithGuild.Forge.CraftingOrderService.GetLoopOrderTown(out _);
                }
                catch
                {
                    loopOrderTown = null;
                }

                var loopParty = MobileParty.MainParty;
                if (loopOrderTown != null
                    && loopParty != null
                    && !ReferenceEquals(loopParty.CurrentSettlement, loopOrderTown))
                {
                    if (TryStartOrderTravel(loopOrderTown, now, out _))
                    {
                        return;
                    }

                    if (_travelDeferredToOperator)
                    {
                        return;
                    }
                }
            }

            // Named weapon price ladder: forge the next missing ladder target (3k, 5k, 10k,
            // 20k, 30k, +10k) with a semantic title before the craft finishes. The coded loop
            // is the Mod authority; run on a cooldown so a failed design never blocks the loop.
            if (canAct && LadderForgeCooldownElapsed(now))
            {
                _ladderLastAttemptUtc = now;
                try
                {
                    if (LadderWeaponForgeService.TryForgeNext(NamedWeaponPriceLadder.ProvenanceMod, out var ladderDetail))
                    {
                        _detail = "named ladder forge: " + ladderDetail;
                        WriteLoopReport();
                        DebugLogger.Test("[TBG LOOP] ladder forge: " + ladderDetail, showInGame: false);
                        return;
                    }

                    DebugLogger.Test("[TBG LOOP] ladder forge skipped: " + (ladderDetail ?? "none"), showInGame: false);
                }
                catch (Exception ex)
                {
                    DebugLogger.Test("[TBG LOOP] ladder forge failed: " + ex.Message, showInGame: false);
                }
            }

            // Currency management comes first: when the party has no smeltable weapons at all,
            // travel to the next town to buy weapons before spending stamina on grunt work
            // (charcoal refinement) or waiting. This needs a smith who can act right now and
            // the resupply cooldown, so the loop never hops towns with every smith exhausted.
            if (tandemMode
                && canAct
                && policy.ResupplyWhenNoSmeltables
                && state.SmeltOptions.Count == 0)
            {
                var tandemTown = MobileParty.MainParty?.CurrentSettlement;
                var tandemTownKey = tandemTown?.StringId ?? (tandemTown == null ? null : SafeSettlementName(tandemTown));
                if (tandemTown != null
                    && tandemTown.IsTown
                    && tandemTownKey != null
                    && !_resupplyVisited.Contains(tandemTownKey)
                    && string.Equals(GetCurrentMenuId(), TownMenuId, StringComparison.Ordinal))
                {
                    _resupplyActive = true;
                    _phase = LoopPhase.Resupply;
                    TickLoopResupply(now);
                    return;
                }
            }

            if (!tandemMode
                && canAct
                && ResupplyCooldownElapsed(now)
                && policy.ResupplyWhenNoSmeltables
                && state.SmeltOptions.Count == 0
                && HasResupplyCandidate(MobileParty.MainParty, policy))
            {
                DebugLogger.Test(
                    "[TBG LOOP] decide resupply first: no smeltable weapons; affordable weapons available",
                    showInGame: false);
                TryStartResupply(state, policy, now);
                return;
            }

            // Part research: while the gang leader dagger order cannot be met with the
            // unlocked parts, craft daggers from the highest-quality unlocked pieces and
            // smelt them. Both steps grant research points, so locked parts unlock (lowest
            // tier first). Once every dagger part is unlocked, research moves on to the next
            // weapon type that still has locked parts.
            if (canAct && BlacksmithGuild.Forge.CraftingOrderService.TryRunLoopDaggerResearch(_source, out var researchDetail))
            {
                DebugLogger.Test("[TBG LOOP] decide part research: " + researchDetail, showInGame: false);
                return;
            }

            // Trade circuit: when a smith can act, visit the next village that supplies
            // hardwood or a missing food type, or the next town that supplies tools, jewelry,
            // wine or oil. This runs before the smithing run so the map lifecycle actually
            // traverses the kingdom's villages and towns, not only smithy towns.
            if (!tandemMode && canAct && CircuitCooldownElapsed(now))
            {
                try
                {
                    if (TryStartCircuitTravel(now, out var circuitTravelDetail))
                    {
                        DebugLogger.Test("[TBG LOOP] circuit travel: " + circuitTravelDetail, showInGame: false);
                        return;
                    }

                    if (_travelDeferredToOperator)
                    {
                        return;
                    }
                }
                catch (Exception ex)
                {
                    DebugLogger.Test("[TBG LOOP] circuit travel failed: " + ex.Message, showInGame: false);
                }
            }

            // Use every point of usable stamina before any waiting begins.
            if (canAct && hasStep)
            {
                _phase = LoopPhase.Run;
                TickLoopRun(now);
                return;
            }

            // Only resupply when no executable work exists even with every smith at full
            // stamina. If stamina alone blocks the remaining smelt steps, wait instead. A
            // resupply travel also needs a smith who can act and the real-time cooldown; while
            // the cooldown runs, the loop idles in Decide until it can travel safely.
            var fullState = CloneStateWithFullStamina(state);
            var fullPlan = BlacksmithingAlgorithm.Plan(fullState, executableOnly: true);
            if (!fullPlan.Steps.Any(IsExecutableStep))
            {
                if (canAct && !tandemMode)
                {
                    if (ResupplyCooldownElapsed(now))
                    {
                        DebugLogger.Test(
                            "[TBG LOOP] decide resupply: smeltables=" + state.SmeltOptions.Count
                            + " planSteps=" + plan.Steps.Count + " fullSteps=" + fullPlan.Steps.Count
                            + " canAct=" + canAct + " hasStep=" + hasStep,
                            showInGame: false);
                        TryStartResupply(state, policy, now);
                        return;
                    }

                    if ((now - _resupplyIdleWriteUtc).TotalMilliseconds >= 1000)
                    {
                        _resupplyIdleWriteUtc = now;
                        _detail = "resting after the last resupply visit: next town in "
                            + ResupplyRemainingSeconds(now).ToString("0", CultureInfo.InvariantCulture)
                            + " real second(s) (town-hopping protection)";
                        WriteLoopReport();
                    }

                    return;
                }
            }

            var hours = ComputeHoursToFull(ReadHeroes(force: true), policy);
            if (hours == int.MaxValue || hours < 0)
            {
                FinishLoop("Blocked", "no party smith can recover stamina");
                return;
            }

            if (hours < 1)
            {
                hours = 1;
            }

            if (tandemMode)
            {
                _phase = LoopPhase.Wait;
                var tandemSettlement = MobileParty.MainParty?.CurrentSettlement;
                _operatorPauseSettlementId = tandemSettlement?.StringId;
                PauseLoopForOperator("tandem mode: waiting for operator to travel or rest");
                return;
            }

            StartLoopWait(hours, now);
        }

        private static void RunTownTradePassForVisit()
        {
            try
            {
                var party = MobileParty.MainParty;
                var settlement = party?.CurrentSettlement;
                if (settlement == null || !settlement.IsTown || settlement.Town == null)
                {
                    return;
                }

                var key = settlement.StringId ?? SafeSettlementName(settlement);
                if (!_tradePassVisited.Add(key))
                {
                    return;
                }

                TownTradeService.TryRunTownTradePass(settlement, out var tradePass, out var tradeDetail);
                if (tradePass == null)
                {
                    DebugLogger.Test("[TBG LOOP] trade pass in " + SafeSettlementName(settlement) + ": " + (tradeDetail ?? "unavailable"), showInGame: false);
                    return;
                }

                _trades.Add(tradePass);
                _detail = "trading in " + SafeSettlementName(settlement) + ": " + tradePass.Detail;
                DebugLogger.Test("[TBG LOOP] trade pass in " + SafeSettlementName(settlement) + ": " + tradePass.Detail, showInGame: false);
                if (tradePass.SoldUnits > 0)
                {
                    InGameNotice.Success(ModDisplay.CompactLine("Blacksmith Loop", "sold " + tradePass.SoldUnits + " red-price trade good(s) in " + SafeSettlementName(settlement) + "."));
                }

                WriteLoopReport();
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG LOOP] trade pass failed: " + ex.Message, showInGame: false);
            }
        }

        private static bool ResupplyCooldownElapsed(DateTime now)
        {
            return _resupplyLastCompletedUtc == DateTime.MinValue
                || (now - _resupplyLastCompletedUtc).TotalSeconds >= ResupplyMinTravelIntervalSeconds;
        }

        private static bool CircuitCooldownElapsed(DateTime now)
        {
            return _circuitLastTravelUtc == DateTime.MinValue
                || (now - _circuitLastTravelUtc).TotalSeconds >= CircuitMinTravelIntervalSeconds;
        }

        private static bool LadderForgeCooldownElapsed(DateTime now)
        {
            return _ladderLastAttemptUtc == DateTime.MinValue
                || (now - _ladderLastAttemptUtc).TotalSeconds >= LadderForgeMinIntervalSeconds;
        }

        private static bool TryStartCircuitTravel(DateTime now, out string detail)
        {
            detail = null;
            var party = MobileParty.MainParty;
            if (party == null)
            {
                return false;
            }

            Settlement stop;
            string reason;
            if (!KingdomTradeCircuitService.TryPickNextStop(party, out stop, out reason, includeFallback: false) || stop == null)
            {
                return false;
            }

            _circuitLastTravelUtc = now;
            _circuitTravelActive = true;
            _resupplyActive = false;
            _orderTravelActive = false;
            if (!TryStartTravelToTown(stop, now, out detail))
            {
                if (!_travelDeferredToOperator)
                {
                    _circuitTravelActive = false;
                }

                return false;
            }

            _phase = LoopPhase.Travel;
            _detail = "trade circuit travel to " + _targetSettlementName + " (" + reason + ")";
            WriteLoopReport();
            return true;
        }

        private static bool OrderTravelCooldownElapsed(DateTime now)
        {
            return _orderTravelLastUtc == DateTime.MinValue
                || (now - _orderTravelLastUtc).TotalSeconds >= OrderTravelMinTravelIntervalSeconds;
        }

        private static double ResupplyRemainingSeconds(DateTime now)
        {
            if (_resupplyLastCompletedUtc == DateTime.MinValue)
            {
                return 0;
            }

            var remaining = ResupplyMinTravelIntervalSeconds - (now - _resupplyLastCompletedUtc).TotalSeconds;
            return remaining < 0 ? 0 : remaining;
        }

        private static bool HasResupplyCandidate(MobileParty party, BlacksmithingPolicy policy)
        {
            if (party == null || policy == null)
            {
                return false;
            }

            var current = party.CurrentSettlement;
            var currentKey = current?.StringId ?? (current == null ? null : SafeSettlementName(current));
            foreach (var settlement in Settlement.All)
            {
                if (settlement == null || !settlement.IsTown)
                {
                    continue;
                }

                var key = settlement.StringId ?? SafeSettlementName(settlement);
                if (_resupplyVisited.Contains(key) || (currentKey != null && key == currentKey))
                {
                    continue;
                }

                if (BlacksmithingResupplyService.TryHasAffordableWeapon(settlement, policy, out _))
                {
                    return true;
                }
            }

            return false;
        }

        private static void TryStartResupply(BlacksmithingState state, BlacksmithingPolicy policy, DateTime now)
        {
            if (!policy.ResupplyWhenNoSmeltables)
            {
                FinishLoop("Complete", "no executable smithing work remains");
                return;
            }

            var party = MobileParty.MainParty;
            if (party == null)
            {
                FinishLoop("Blocked", "main party unavailable");
                return;
            }

            var current = party.CurrentSettlement;
            if (current != null)
            {
                if (!current.IsTown)
                {
                    var steps = new List<AssistiveTravelStep>();
                    if (!SettlementLeaveHelper.TryLeaveTown(steps, out _, out _, out var leaveReason))
                    {
                        FinishLoop("Blocked", "cannot leave " + SafeSettlementName(current) + ": " + (leaveReason ?? "leave failed"));
                        return;
                    }

                    _detail = "left " + SafeSettlementName(current) + "; next town for weapon resupply";
                    WriteLoopReport();
                    return;
                }

                _resupplyVisited.Add(current.StringId ?? SafeSettlementName(current));
            }

            Settlement best = null;
            var bestDistance = float.MaxValue;
            var origin = party.GetPosition2D;
            foreach (var settlement in Settlement.All)
            {
                if (settlement == null || !settlement.IsTown)
                {
                    continue;
                }

                var key = settlement.StringId ?? SafeSettlementName(settlement);
                if (_resupplyVisited.Contains(key))
                {
                    continue;
                }

                if (!BlacksmithingResupplyService.TryHasAffordableWeapon(settlement, policy, out _))
                {
                    continue;
                }

                var distance = origin.Distance(settlement.GetPosition2D);
                if (distance < bestDistance)
                {
                    bestDistance = distance;
                    best = settlement;
                }
            }

            if (best == null)
            {
                FinishLoop("Complete", "no executable smithing work remains and no town has an affordable weapon to buy");
                return;
            }

            _orderTravelActive = false;
            _resupplyActive = true;
            if (!TryStartTravelToTown(best, now, out var travelDetail))
            {
                if (_travelDeferredToOperator)
                {
                    return;
                }

                _resupplyActive = false;
                FinishLoop("Blocked", travelDetail ?? "resupply travel start failed");
                return;
            }

            _phase = LoopPhase.Travel;
            _detail = "traveling to " + _targetSettlementName + " to buy expensive weapons for smelting";
            WriteLoopReport();
            InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "no smeltables left; going to " + _targetSettlementName + " to buy weapons."));
            DebugLogger.Test("[TBG LOOP] resupply travel to " + _targetSettlementName + " detail=" + travelDetail, showInGame: false);
        }

        private static bool TryStartOrderTravel(Settlement orderTown, DateTime now, out string detail)
        {
            detail = null;
            if (orderTown == null)
            {
                detail = "no order town";
                return false;
            }

            _orderTravelLastUtc = now;
            _orderTravelActive = true;
            _resupplyActive = false;
            if (!TryStartTravelToTown(orderTown, now, out detail))
            {
                if (!_travelDeferredToOperator)
                {
                    _orderTravelActive = false;
                }

                return false;
            }

            _phase = LoopPhase.Travel;
            _detail = "traveling to " + _targetSettlementName + " to complete the dagger order";
            WriteLoopReport();
            InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "dagger order ready; going to " + _targetSettlementName + "."));
            DebugLogger.Test("[TBG LOOP] order travel to " + _targetSettlementName + " detail=" + detail, showInGame: false);
            return true;
        }

        private static void TickLoopResupply(DateTime now)
        {
            var party = MobileParty.MainParty;
            if (party == null)
            {
                FinishLoop("Blocked", "main party unavailable");
                return;
            }

            var settlement = party.CurrentSettlement;
            if (settlement == null)
            {
                _phase = LoopPhase.Travel;
                return;
            }

            if (!settlement.IsTown)
            {
                _resupplyActive = false;
                _phase = LoopPhase.Resolve;
                return;
            }

            var menuId = GetCurrentMenuId();
            if (menuId != TownMenuId)
            {
                // Never force the town menu over an operator screen (smithy, tavern, character
                // sheet, etc.). Pause and resume after the operator is idle on the town menu.
                PauseLoopForOperator("operator opened screen '" + (menuId ?? "none") + "'; paused until idle");
                return;
            }

            var config = BlacksmithingConfig.Load(Path.Combine(BasePath.Name, BlacksmithingConfig.ConfigFileName));
            var policy = config.Policy ?? new BlacksmithingPolicy();
            var townKey = settlement.StringId ?? SafeSettlementName(settlement);
            _resupplyVisited.Add(townKey);
            _resupplyActive = false;
            _orderTravelActive = false;

            var record = new ResupplyRecord
            {
                AtUtc = DateTime.UtcNow.ToString("o"),
                Settlement = SafeSettlementName(settlement)
            };

            try
            {
                SettlementNavigationHelper.TryEnsureSettlementInterior(out _);
            }
            catch
            {
            }

            var bought = false;
            try
            {
                bought = BlacksmithingResupplyService.TryBuyBestWeapons(
                    settlement,
                    policy,
                    policy.ResupplyMaxWeaponsPerTown,
                    out var offers,
                    out var buyDetail);
                if (bought)
                {
                    foreach (var offer in offers)
                    {
                        record.Bought.Add(offer.ItemName + "@" + offer.Price + " [" + offer.ItemType + "]");
                    }
                }

                record.Detail = buyDetail ?? (bought ? "bought weapons" : "no affordable weapon");
            }
            catch (Exception ex)
            {
                record.Detail = "resupply exception: " + ex.Message;
            }

            _resupplies.Add(record);
            _resupplyLastCompletedUtc = DateTime.UtcNow;
            _detail = "resupply in " + SafeSettlementName(settlement) + ": " + record.Detail;
            DebugLogger.Test("[TBG LOOP] resupply " + SafeSettlementName(settlement) + " bought=" + record.Bought.Count + " detail=" + record.Detail, showInGame: false);
            if (bought && record.Bought.Count > 0)
            {
                InGameNotice.Success(ModDisplay.CompactLine("Blacksmith Loop", "bought " + record.Bought.Count + " weapon(s) in " + SafeSettlementName(settlement) + " to smelt."));
            }

            _phase = LoopPhase.Decide;
            WriteLoopReport();
            TickLoopDecide(now);
        }

        private static void StartLoopWait(int hours, DateTime now)
        {
            if (OperatorModeService.IsOperatorDrivenTravel())
            {
                _phase = LoopPhase.Wait;
                var tandemSettlement = MobileParty.MainParty?.CurrentSettlement;
                _operatorPauseSettlementId = tandemSettlement?.StringId;
                PauseLoopForOperator("tandem mode: waiting for operator to travel or rest");
                return;
            }

            var heroes = ReadHeroes(force: false);
            _waitTargetHours = hours;
            _waitStartStamina.Clear();
            _waitRosterNames.Clear();
            foreach (var hero in heroes)
            {
                _waitRosterNames.Add(hero.Name);
                if (hero.StaminaKnown)
                {
                    _waitStartStamina[hero.Name] = hero.Stamina;
                }
            }

            var record = new WaitRecord
            {
                Index = _waitCount + 1,
                TargetHours = hours,
                StartingStamina = new Dictionary<string, int>(_waitStartStamina, StringComparer.Ordinal),
                Reason = "no smith can act; waiting until the earliest smith reaches 100% stamina or a companion returns from a mission with usable stamina"
            };

            if (!TryStartTownWait(out var waitDetail))
            {
                record.StartedUtc = now.ToString("o");
                record.Reason = "start_failed: " + waitDetail;
                _waits.Add(record);
                FinishLoop("Blocked", "cannot start town wait: " + waitDetail);
                return;
            }

            _waitCount++;
            now = DateTime.UtcNow;
            record.StartedUtc = _waitStartedUtc.ToString("o");
            record.StartedCampaignHours = _waitStartCampaignHours;
            _waits.Add(record);
            _phase = LoopPhase.Wait;
            _detail = "waiting in " + (GameSessionState.CurrentSettlementName ?? "town") + " for the next smith to reach 100% stamina (" + hours + " in-game hour(s) predicted)";
            WriteLoopReport();
            InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", "waiting in town for full stamina (" + hours + "h predicted)."));
            DebugLogger.Test("[TBG LOOP] wait start predictedHours=" + hours + " campaignHours=" + _waitStartCampaignHours.ToString("0.###", CultureInfo.InvariantCulture), showInGame: false);
            GranularActivityService.RestStep(
                "rest_start",
                "resting in " + (GameSessionState.CurrentSettlementName ?? "town") + " for " + hours + " predicted hour(s)",
                GameSessionState.CurrentSettlementName ?? "town",
                hours);
            GranularActivityService.Notify(
                "Rest",
                "rest_start",
                "Resting in " + (GameSessionState.CurrentSettlementName ?? "town") + " for up to " + hours
                    + " in-game hour(s) to recover smithing stamina.",
                TbgNotificationStyle.DefaultIconStyle,
                "info");
        }

        private static void TickLoopWait(DateTime now)
        {
            if (OperatorModeService.IsOperatorDrivenTravel())
            {
                TickTandemWait(now);
                return;
            }

            var heroes = ReadHeroes(force: false);
            if (heroes.Count == 0)
            {
                FinishLoop("Blocked", "no party hero stamina available");
                return;
            }

            if (!EnsureWaitRunning(out var waitDetail))
            {
                // Operator-first: if the operator closed the wait, opened another screen, or left
                // the town, pause at once. Never re-open the wait menu or fight the operator.
                PauseLoopForOperator("wait interrupted: " + (waitDetail ?? "operator input"));
                return;
            }

            // Stop the wait as soon as any smith reaches 100% stamina, or as soon as a companion
            // arrives from a mission with usable stamina. Never let a full smith sit at 100%.
            var reachedFull = false;
            var reachedFullNames = new List<string>();
            var missionReturn = false;
            var missionReturnNames = new List<string>();
            foreach (var hero in heroes)
            {
                if (!hero.StaminaKnown)
                {
                    continue;
                }

                if (hero.MaxStamina > 0 && hero.Stamina >= hero.MaxStamina)
                {
                    reachedFull = true;
                    reachedFullNames.Add(hero.Name);
                }

                if (hero.Stamina >= _waitLockThreshold && !_waitRosterNames.Contains(hero.Name))
                {
                    missionReturn = true;
                    missionReturnNames.Add(hero.Name);
                }
            }

            var hoursElapsed = ReadCampaignHours() - _waitStartCampaignHours;
            var realElapsed = (float)(now - _waitStartedUtc).TotalSeconds;
            var capHours = Math.Max(_waitTargetHours + 2, 4);
            var evaluate = reachedFull
                || missionReturn
                || hoursElapsed >= capHours
                || hoursElapsed > LoopWaitMaxCampaignHours
                || realElapsed > LoopWaitMaxRealSeconds;

            if (!evaluate)
            {
                return;
            }

            StopSettlementWait();
            var reason = reachedFull
                ? "reached_full"
                : (missionReturn ? "mission_return" : "reevaluated_after_cap");
            FinalizeWaitRecord(heroes, hoursElapsed, realElapsed, reason);
            if (reachedFull)
            {
                _detail = "stopped waiting after " + hoursElapsed.ToString("0.##", CultureInfo.InvariantCulture) + " in-game hour(s): " + string.Join(", ", reachedFullNames) + " reached 100% stamina; spending stamina";
            }
            else if (missionReturn)
            {
                _detail = "stopped waiting after " + hoursElapsed.ToString("0.##", CultureInfo.InvariantCulture) + " in-game hour(s): " + string.Join(", ", missionReturnNames) + " returned from a mission with usable stamina; spending stamina";
            }
            else
            {
                _detail = "wait reached cap after " + hoursElapsed.ToString("0.##", CultureInfo.InvariantCulture) + " in-game hour(s); re-evaluating";
            }

            _phase = LoopPhase.Decide;
            WriteLoopReport();
            DebugLogger.Test("[TBG LOOP] wait stop reason=" + reason + " detail=" + _detail, showInGame: false);
            GranularActivityService.RestStep(
                "rest_stop",
                _detail,
                GameSessionState.CurrentSettlementName ?? "town",
                _waitTargetHours,
                hoursElapsed,
                reason);
            GranularActivityService.Notify(
                "Rest",
                "rest_stop",
                _detail,
                TbgNotificationStyle.DefaultIconStyle,
                reason == "reached_full" ? "success" : "info");
        }

        private static int ComputeHoursToFull(List<HeroSample> heroes, BlacksmithingPolicy policy)
        {
            var best = int.MaxValue;
            foreach (var hero in heroes)
            {
                if (!hero.StaminaKnown)
                {
                    continue;
                }

                var target = hero.MaxStamina > 0 ? hero.MaxStamina : policy.StaminaLockThreshold;
                if (target <= policy.StaminaLockThreshold)
                {
                    target = policy.StaminaLockThreshold;
                }

                var hours = StaminaRegenMath.HoursToReach(hero.Stamina, target, Math.Max(1, hero.NativeHourlyRate));
                if (hours < best)
                {
                    best = hours;
                }
            }

            return best;
        }

        private static void TickLoopRun(DateTime now)
        {
            var runParty = MobileParty.MainParty;
            if (runParty == null || runParty.CurrentSettlement == null || !runParty.CurrentSettlement.IsTown || GetCurrentMenuId() != TownMenuId)
            {
                PauseLoopForOperator("operator opened another screen; paused until idle");
                return;
            }

            var ok = BlacksmithingService.RunNow(LoopCommand);
            var executed = BlacksmithingService.LastExecutedCount;
            _cycles++;
            _runs.Add(new RunRecord
            {
                Index = _cycles,
                AtUtc = DateTime.UtcNow.ToString("o"),
                Executed = executed,
                Ok = ok,
                Detail = BlacksmithingService.LastFailReason ?? ("executed=" + executed)
            });

            if (executed > 0)
            {
                _totalActions += executed;
            }

            if (!ok)
            {
                _runFailures++;
                var reason = BlacksmithingService.LastFailReason ?? "blacksmithing run blocked";
                if (_runFailures >= LoopMaxConsecutiveRunFailures)
                {
                    FinishLoop(
                        "Blocked",
                        reason + " (after " + _runFailures + " consecutive failed runs)");
                    return;
                }

                _lastRunDetail = "failed: " + reason + " (consecutiveFailures=" + _runFailures + ")";
                _detail = "smithing run failed, re-evaluating: " + reason;
                _phase = LoopPhase.Decide;
                WriteLoopReport();
                DebugLogger.Test("[TBG LOOP] run failed cycle=" + _cycles + " consecutive=" + _runFailures + " reason=" + reason, showInGame: false);
                return;
            }

            _runFailures = 0;
            _lastRunDetail = "executed=" + executed + " totalActions=" + _totalActions;
            _detail = "ran smithing: " + _lastRunDetail;
            _phase = LoopPhase.Decide;
            WriteLoopReport();
            DebugLogger.Test("[TBG LOOP] run cycle=" + _cycles + " executed=" + executed + " total=" + _totalActions, showInGame: false);
        }

        private static void FinishLoop(string status, string detail)
        {
            AutoTravelConsentService.CancelPending(LoopCommand, "loop finished");
            StopSettlementWait();
            _travelOperatorApproved = false;
            _travelDeferredToOperator = false;
            _status = status;
            _detail = detail;
            _completedUtc = DateTime.UtcNow;
            _mode = RunMode.None;
            _phase = LoopPhase.Done;
            BlacksmithingAutopilotService.OnLoopFinished(status, detail);
            WriteLoopReport();
            ForgeStatus.SetTest(LoopCommand, status == "Complete" ? "PASS" : (status == "Aborted" ? "PASS" : "BLOCKED"), detail);
            var line = "done: " + status + " cycles=" + _cycles + " actions=" + _totalActions + " waits=" + _waitCount;
            if (status == "Complete")
            {
                InGameNotice.Success(ModDisplay.CompactLine("Blacksmith Loop", line + " (" + detail + ")"));
            }
            else if (status == "Aborted")
            {
                InGameNotice.Info(ModDisplay.CompactLine("Blacksmith Loop", line + " (" + detail + ")"));
            }
            else
            {
                InGameNotice.Blocked(ModDisplay.CompactLine("Blacksmith Loop", line + " (" + detail + ")"));
            }

            DebugLogger.Test("[TBG LOOP] finish status=" + status + " detail=" + detail + " cycles=" + _cycles + " actions=" + _totalActions + " waits=" + _waitCount, showInGame: false);
        }

        private static void FinishProbe(string status, string detail)
        {
            StopSettlementWait();
            _status = status;
            _detail = detail;
            _completedUtc = DateTime.UtcNow;
            _mode = RunMode.None;
            WriteProbeReport();
            ForgeStatus.SetTest(MeasureCommand, status == "Complete" ? "PASS" : (status == "Aborted" ? "PASS" : "BLOCKED"), detail);
            if (status == "Complete")
            {
                InGameNotice.Success(ModDisplay.CompactLine("Stamina Probe", detail));
            }
            else
            {
                InGameNotice.Blocked(ModDisplay.CompactLine("Stamina Probe", status + ": " + detail));
            }

            DebugLogger.Test("[TBG PROBE] finish status=" + status + " detail=" + detail, showInGame: false);
        }

        // ------------------------------------------------------------------
        // Town wait menu helpers (vanilla "Wait here for some time" path)
        // ------------------------------------------------------------------

        private static bool TryStartTownWait(out string detail)
        {
            detail = null;
            if (Campaign.Current == null)
            {
                detail = "campaign unavailable";
                return false;
            }

            var party = MobileParty.MainParty;
            if (party == null || party.CurrentSettlement == null)
            {
                detail = "party is not inside a settlement";
                return false;
            }

            var menuId = GetCurrentMenuId();
            if (menuId == TownWaitMenuId)
            {
                _waitActive = true;
                _waitStartedUtc = DateTime.UtcNow;
                _waitStartCampaignHours = ReadCampaignHours();
                return true;
            }

            if (menuId != TownMenuId)
            {
                detail = "town menu is not open (menu=" + (menuId ?? "none") + ")";
                return false;
            }

            try
            {
                GameMenu.SwitchToMenu(TownWaitMenuId);
                _waitActive = true;
                _waitStartedUtc = DateTime.UtcNow;
                _waitStartCampaignHours = ReadCampaignHours();
                return true;
            }
            catch (Exception ex)
            {
                detail = "SwitchToMenu(" + TownWaitMenuId + ") failed: " + ex.Message;
                return false;
            }
        }

        private static bool EnsureWaitRunning(out string detail)
        {
            detail = null;
            if (Campaign.Current == null)
            {
                detail = "campaign unavailable";
                return false;
            }

            var party = MobileParty.MainParty;
            if (party == null || party.CurrentSettlement == null || !party.CurrentSettlement.IsTown)
            {
                detail = "operator left the town";
                return false;
            }

            var menuId = GetCurrentMenuId();
            if (menuId == TownWaitMenuId)
            {
                if (Campaign.Current.TimeControlMode == CampaignTimeControlMode.Stop)
                {
                    try
                    {
                        Campaign.Current.TimeControlMode = CampaignTimeControlMode.UnstoppableFastForward;
                    }
                    catch (Exception ex)
                    {
                        detail = "cannot resume wait clock: " + ex.Message;
                        return false;
                    }
                }

                return true;
            }

            // Never re-enter the wait menu after the operator closed it or opened another screen.
            if (menuId == TownMenuId)
            {
                detail = "operator closed the town wait";
                return false;
            }

            detail = "operator opened screen '" + (menuId ?? "none") + "'";
            return false;
        }

        private static void StopSettlementWait()
        {
            _waitActive = false;
            try
            {
                if (Campaign.Current == null)
                {
                    return;
                }

                var menuId = GetCurrentMenuId();
                if (menuId == TownWaitMenuId)
                {
                    GameMenu.SwitchToMenu(TownMenuId);
                }
                else if (Campaign.Current.TimeControlMode != CampaignTimeControlMode.Stop)
                {
                    Campaign.Current.TimeControlMode = CampaignTimeControlMode.Stop;
                }
            }
            catch
            {
                try
                {
                    if (Campaign.Current != null)
                    {
                        Campaign.Current.TimeControlMode = CampaignTimeControlMode.Stop;
                    }
                }
                catch
                {
                }
            }
        }

        // ------------------------------------------------------------------
        // State helpers
        // ------------------------------------------------------------------

        private static void ResetProbeState()
        {
            _probeHeroes.Clear();
            _probeSamples.Clear();
            _lastSampleStamina.Clear();
            _lastProbeHourIndex = int.MinValue;
            _waitActive = false;
            _probeWaitStartUtc = DateTime.UtcNow;
            _probeStartCampaignHours = ReadCampaignHours();
        }

        private static void ResetLoopState()
        {
            _cycles = 0;
            _totalActions = 0;
            _runFailures = 0;
            _waitCount = 0;
            _lastRunDetail = null;
            _waits.Clear();
            _runs.Clear();
            _waitActive = false;
            _waitStartStamina.Clear();
            _waitRosterNames.Clear();
            _resupplyActive = false;
            _orderTravelActive = false;
            _circuitTravelActive = false;
            _buildQueueVisitSettlementId = null;
            _orderTravelLastUtc = DateTime.MinValue;
            _circuitLastTravelUtc = DateTime.MinValue;
            _ladderLastAttemptUtc = DateTime.MinValue;
            KingdomTradeCircuitService.ResetVisited();
            _resupplyVisited.Clear();
            _tradePassVisited.Clear();
            _trades.Clear();
            _resupplies.Clear();
            _resupplyLastCompletedUtc = DateTime.MinValue;
            _resupplyIdleWriteUtc = DateTime.MinValue;
            _travelTarget = null;
            _targetSettlementName = null;
            _travelStartedUtc = default(DateTime);
            _lastTravelAttemptUtc = DateTime.MinValue;
            _travelAttempts = 0;
            _travelOperatorApproved = false;
            _travelDeferredToOperator = false;
            _autoTravelDeclinedTarget = null;
            _autoTravelDeclinedFromSettlementId = null;
            AutoTravelConsentService.CancelPending(LoopCommand, "loop reset");
            _travels.Clear();
            _operatorPaused = false;
            _operatorPauseReason = null;
            _operatorPauseStartedUtc = DateTime.MinValue;
            _operatorPauseSettlementId = null;
            _lastPauseLogKey = null;
        }

        private static bool StaminaChanged(List<HeroSample> heroes)
        {
            foreach (var hero in heroes)
            {
                if (!hero.StaminaKnown)
                {
                    continue;
                }

                if (!_lastSampleStamina.TryGetValue(hero.Name, out var prior) || prior != hero.Stamina)
                {
                    return true;
                }
            }

            return false;
        }

        private static void RecordProbeSample(List<HeroSample> heroes, float campaignHours, float realSeconds, DateTime now)
        {
            var sample = new ProbeSample
            {
                RealUtc = now.ToString("o"),
                RealSeconds = realSeconds,
                CampaignHours = campaignHours,
                HourIndex = (int)Math.Floor(campaignHours - _probeStartCampaignHours)
            };

            foreach (var hero in heroes)
            {
                if (!hero.StaminaKnown)
                {
                    continue;
                }

                sample.Heroes[hero.Name] = hero.Stamina;
                var prior = _lastSampleStamina.ContainsKey(hero.Name) ? _lastSampleStamina[hero.Name] : hero.Stamina;
                sample.Deltas[hero.Name] = hero.Stamina - prior;
                _lastSampleStamina[hero.Name] = hero.Stamina;
            }

            _probeSamples.Add(sample);
            _lastProbeHourIndex = sample.HourIndex;

            foreach (var info in _probeHeroes)
            {
                if (info.FullObservedHours >= 0)
                {
                    continue;
                }

                if (sample.Heroes.TryGetValue(info.Name, out var stamina) && info.MaxStamina > 0 && stamina >= info.MaxStamina)
                {
                    info.FullObservedHours = campaignHours - _probeStartCampaignHours;
                    info.FullObservedRealSeconds = realSeconds;
                    info.FullObservedUtc = sample.RealUtc;
                }
            }
        }

        private static void FinalizeWaitRecord(List<HeroSample> heroes, float hoursElapsed, float realSeconds, string reason)
        {
            var record = _waits.Count > 0 ? _waits[_waits.Count - 1] : null;
            if (record == null)
            {
                return;
            }

            record.EndedUtc = DateTime.UtcNow.ToString("o");
            record.EndedCampaignHours = ReadCampaignHours();
            record.HoursElapsed = hoursElapsed;
            record.RealSeconds = realSeconds;
            record.Reason = reason;
            foreach (var hero in heroes)
            {
                if (hero.StaminaKnown)
                {
                    record.EndingStamina[hero.Name] = hero.Stamina;
                }
            }
        }

        /// <summary>
        /// Game-free clone with every known smith at full stamina, used to decide whether
        /// executable work would exist once the party finishes resting.
        /// </summary>
        private static BlacksmithingState CloneStateWithFullStamina(BlacksmithingState state)
        {
            var clone = new BlacksmithingState
            {
                Inventory = state.Inventory,
                CurrencyTargets = state.CurrencyTargets,
                ItemTargets = state.ItemTargets,
                RefineFormulas = state.RefineFormulas,
                SmeltOptions = state.SmeltOptions,
                ForgeOptions = state.ForgeOptions,
                Policy = state.Policy,
                Heroes = new List<SmithingHeroState>()
            };

            foreach (var hero in state.Heroes)
            {
                clone.Heroes.Add(new SmithingHeroState
                {
                    Name = hero.Name,
                    IsMainHero = hero.IsMainHero,
                    CraftingSkill = hero.CraftingSkill,
                    Stamina = hero.StaminaKnown ? Math.Max(hero.Stamina, hero.MaxStamina) : hero.Stamina,
                    MaxStamina = hero.MaxStamina,
                    StaminaKnown = hero.StaminaKnown,
                    DoubleRefresh = hero.DoubleRefresh,
                    Perks = hero.Perks
                });
            }

            return clone;
        }

        private static int ComputeHoursToUsable(List<HeroSample> heroes, int staminaLockThreshold)
        {
            var stamina = new List<int>();
            var rates = new List<int>();
            foreach (var hero in heroes)
            {
                if (!hero.StaminaKnown)
                {
                    continue;
                }

                stamina.Add(hero.Stamina);
                rates.Add(Math.Max(1, hero.NativeHourlyRate));
            }

            return StaminaRegenMath.HoursUntilAnyHeroUsable(stamina.ToArray(), rates.ToArray(), staminaLockThreshold);
        }

        private static Settlement FindNearestTown(MobileParty party)
        {
            if (party == null)
            {
                return null;
            }

            Settlement best = null;
            var bestDistance = float.MaxValue;
            var current = party.CurrentSettlement;
            try
            {
                var origin = party.GetPosition2D;
                foreach (var settlement in Settlement.All)
                {
                    if (settlement == null || !settlement.IsTown || ReferenceEquals(settlement, current))
                    {
                        continue;
                    }

                    // Hostile towns (faction at war with the player) have no town options;
                    // never travel there for smithing.
                    if (HostileSettlementGuard.IsHostileToPlayer(settlement))
                    {
                        continue;
                    }

                    // A besieged town opens the join_siege_event event menu, not the town menu.
                    if (TownTargetGuard.IsBesieged(settlement))
                    {
                        continue;
                    }

                    var distance = origin.Distance(settlement.GetPosition2D);
                    if (distance < bestDistance)
                    {
                        bestDistance = distance;
                        best = settlement;
                    }
                }
            }
            catch
            {
            }

            return best;
        }

        private static string GetCurrentMenuId()
        {
            try
            {
                // MenuContext.StringId is a generated instance id (MenuContext_N); the live
                // menu string id is the MapState's GameMenuId while a menu is open.
                if (GameStateManager.Current?.ActiveState is MapState mapState && mapState.AtMenu)
                {
                    return mapState.GameMenuId;
                }
            }
            catch
            {
            }

            return null;
        }

        private static float ReadCampaignHours()
        {
            try
            {
                return (float)CampaignTime.Now.ToHours;
            }
            catch
            {
                return 0f;
            }
        }

        private static string SafeSettlementName(Settlement settlement)
        {
            if (settlement == null)
            {
                return "(unknown)";
            }

            try
            {
                var name = settlement.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? settlement.StringId : name;
            }
            catch
            {
                return settlement.StringId ?? "(unknown)";
            }
        }

        private static string SafeHeroName(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? "(unnamed)" : name;
            }
            catch
            {
                return "(unnamed)";
            }
        }

        // ------------------------------------------------------------------
        // Live hero/stamina reads
        // ------------------------------------------------------------------

        private static List<HeroSample> ReadHeroes(bool force)
        {
            if (!force && _heroCache.Count > 0 && (DateTime.UtcNow - _heroCacheUtc).TotalMilliseconds < HeroReadThrottleMs)
            {
                return _heroCache;
            }

            var list = new List<HeroSample>();
            try
            {
                var heroes = CompanionSmithingQueueService.GetSmithyAvailableHeroes();
                foreach (var hero in heroes)
                {
                    if (hero == null)
                    {
                        continue;
                    }

                    var stamina = 0;
                    var max = 100;
                    var known = false;
                    if (SmithingStaminaReader.TryPeekStamina(hero, out stamina, out max, out _))
                    {
                        known = true;
                    }
                    else if (SmithingStaminaReader.TryReadStamina(hero, out stamina, out max))
                    {
                        known = true;
                    }

                    var skill = 0;
                    try
                    {
                        skill = hero.GetSkillValue(DefaultSkills.Crafting);
                    }
                    catch
                    {
                    }

                    var doubleRefresh = false;
                    try
                    {
                        doubleRefresh = SmithingForgeApi.HasFastRefreshPerk(hero, new List<string>());
                    }
                    catch
                    {
                    }

                    var staminaPerkOwned = false;
                    var staminaPerkBonus = 0.0;
                    try
                    {
                        var staminaPerk = DefaultPerks.Athletics.Stamina;
                        if (staminaPerk != null && hero.GetPerkValue(staminaPerk))
                        {
                            staminaPerkOwned = true;
                            staminaPerkBonus = staminaPerk.PrimaryBonus;
                        }
                    }
                    catch
                    {
                    }

                    var formulaRate = StaminaRegenMath.HourlyRecoveryRate(skill, staminaPerkOwned, staminaPerkBonus);
                    int nativeRate;
                    if (!TryReadNativeHourlyRate(hero, out nativeRate))
                    {
                        nativeRate = formulaRate;
                    }

                    list.Add(new HeroSample
                    {
                        Name = SafeHeroName(hero),
                        IsMainHero = hero == Hero.MainHero,
                        CraftingSkill = skill,
                        Stamina = stamina,
                        MaxStamina = max,
                        StaminaKnown = known,
                        DoubleRefresh = doubleRefresh,
                        StaminaPerkOwned = staminaPerkOwned,
                        StaminaPerkBonus = staminaPerkBonus,
                        NativeHourlyRate = nativeRate,
                        BaseHourlyRate = StaminaRegenMath.BaseHourlyRecoveryRate(skill),
                        FormulaHourlyRate = formulaRate
                    });
                }
            }
            catch
            {
            }

            _heroCache = list;
            _heroCacheUtc = DateTime.UtcNow;
            return list;
        }

        private static bool TryReadNativeHourlyRate(Hero hero, out int rate)
        {
            rate = 0;
            try
            {
                if (Campaign.Current == null || hero == null)
                {
                    return false;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return false;
                }

                // GetStaminaHourlyRecoveryRate is a static method taking (Hero); BindingFlags.Static
                // is required or GetMethod returns null and the caller silently falls back to the
                // base formula (which misses the Athletics Stamina perk bonus).
                MethodInfo method = null;
                var methods = typeof(CraftingCampaignBehavior).GetMethods(
                    BindingFlags.Static | BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                foreach (var candidate in methods)
                {
                    if (!string.Equals(candidate.Name, "GetStaminaHourlyRecoveryRate", StringComparison.Ordinal))
                    {
                        continue;
                    }

                    var parameters = candidate.GetParameters();
                    if (parameters.Length == 1 && parameters[0].ParameterType == typeof(Hero))
                    {
                        method = candidate;
                        break;
                    }
                }

                if (method == null)
                {
                    return false;
                }

                var target = method.IsStatic ? null : behavior;
                var result = method.Invoke(target, new object[] { hero });
                if (result == null)
                {
                    return false;
                }

                rate = Convert.ToInt32(result, CultureInfo.InvariantCulture);
                return rate > 0;
            }
            catch
            {
                return false;
            }
        }

        // ------------------------------------------------------------------
        // Reports
        // ------------------------------------------------------------------

        private static void WriteProbeReport()
        {
            try
            {
                var now = DateTime.UtcNow;
                var heroes = _heroCache.Count > 0 ? _heroCache : ReadHeroes(force: true);
                var campaignHours = ReadCampaignHours();
                var hoursElapsed = Math.Max(0f, campaignHours - _probeStartCampaignHours);
                var realSeconds = Math.Max(0.0, (now - _probeWaitStartUtc).TotalSeconds);
                var realPerHour = hoursElapsed > 0.001f ? realSeconds / hoursElapsed : 0.0;
                var settlement = GameSessionState.CurrentSettlementName ?? SafeSettlementName(MobileParty.MainParty?.CurrentSettlement);

                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"generatedUtc\": " + J(now.ToString("o")) + ",");
                sb.AppendLine("  \"source\": " + J(_source) + ",");
                sb.AppendLine("  \"mode\": \"probe\",");
                sb.AppendLine("  \"status\": " + J(_status) + ",");
                sb.AppendLine("  \"detail\": " + J(_detail) + ",");
                sb.AppendLine("  \"startedUtc\": " + J(_startedUtc == default(DateTime) ? null : _startedUtc.ToString("o")) + ",");
                sb.AppendLine("  \"completedUtc\": " + J(_completedUtc == default(DateTime) ? null : _completedUtc.ToString("o")) + ",");
                sb.AppendLine("  \"settlement\": " + J(settlement) + ",");
                sb.AppendLine("  \"waitMenu\": \"" + TownWaitMenuId + "\",");
                sb.AppendLine("  \"realSecondsElapsed\": " + F(realSeconds) + ",");
                sb.AppendLine("  \"campaignHoursElapsed\": " + F(hoursElapsed) + ",");
                sb.AppendLine("  \"realSecondsPerCampaignHour\": " + F(realPerHour) + ",");
                sb.AppendLine("  \"theory\": {");
                sb.AppendLine("    \"hourlyRecovery\": \"5 + round(craftingSkill * 0.025) plus perk bonus when the Stamina recovery perk is owned\",");
                sb.AppendLine("    \"maxStamina\": \"100 + round(craftingSkill * 0.5)\",");
                sb.AppendLine("    \"application\": \"once per in-game hour by CraftingCampaignBehavior.HourlyTick, only while hero.CurrentSettlement != null (inside a settlement)\",");
                sb.AppendLine("    \"perkBonus\": \"rate = rate + Round(rate * perk.PrimaryBonus) when Hero.GetPerkValue(Athletics.Stamina) is true\",");
                sb.AppendLine("    \"tickPhase\": \"HourlyTick fires on the game's hourly clock boundary; the first tick after a wait starts lands between 0 and 1 in-game hour later, so observedHoursToFull can be up to one hour under the integer tick count\",");
                sb.AppendLine("    \"nativeSource\": \"reflection over CraftingCampaignBehavior.HourlyTick / GetStaminaHourlyRecoveryRate / GetMaxHeroCraftingStamina\"");
                sb.AppendLine("  },");
                sb.AppendLine("  \"heroes\": [");
                for (var i = 0; i < _probeHeroes.Count; i++)
                {
                    var info = _probeHeroes[i];
                    var current = heroes.FirstOrDefault(h => string.Equals(h.Name, info.Name, StringComparison.Ordinal));
                    var staminaNow = current != null ? current.Stamina : info.StaminaStart;
                    var maxStamina = current != null && current.MaxStamina > 0 ? current.MaxStamina : info.MaxStamina;
                    var observedMaxDelta = 0;
                    foreach (var probeSample in _probeSamples)
                    {
                        if (probeSample.Deltas.TryGetValue(info.Name, out var delta) && delta > observedMaxDelta)
                        {
                            observedMaxDelta = delta;
                        }
                    }

                    var predictedHours = StaminaRegenMath.HoursToReach(info.StaminaStart, maxStamina, info.NativeHourlyRate);
                    var predictedReal = predictedHours == int.MaxValue ? 0.0 : predictedHours * realPerHour;
                    sb.AppendLine("    {");
                    sb.AppendLine("      \"name\": " + J(info.Name) + ",");
                    sb.AppendLine("      \"isMainHero\": " + B(info.IsMainHero) + ",");
                    sb.AppendLine("      \"craftingSkill\": " + info.CraftingSkill + ",");
                    sb.AppendLine("      \"maxStamina\": " + maxStamina + ",");
                    sb.AppendLine("      \"staminaStart\": " + info.StaminaStart + ",");
                    sb.AppendLine("      \"staminaNow\": " + staminaNow + ",");
                    sb.AppendLine("      \"doubleRefresh\": " + B(info.DoubleRefresh) + ",");
                    sb.AppendLine("      \"staminaPerkOwned\": " + B(info.StaminaPerkOwned) + ",");
                    sb.AppendLine("      \"staminaPerkPrimaryBonus\": " + F(info.StaminaPerkBonus) + ",");
                    sb.AppendLine("      \"hourlyRateNative\": " + info.NativeHourlyRate + ",");
                    sb.AppendLine("      \"hourlyRateBaseFormula\": " + info.BaseHourlyRate + ",");
                    sb.AppendLine("      \"hourlyRateFormula\": " + info.FormulaHourlyRate + ",");
                    sb.AppendLine("      \"observedMaxHourlyDelta\": " + observedMaxDelta + ",");
                    sb.AppendLine("      \"predictedHoursToFull\": " + (predictedHours == int.MaxValue ? "null" : predictedHours.ToString(CultureInfo.InvariantCulture)) + ",");
                    sb.AppendLine("      \"predictedRealSecondsToFull\": " + F(predictedReal) + ",");
                    sb.AppendLine("      \"observedHoursToFull\": " + (info.FullObservedHours < 0 ? "null" : F(info.FullObservedHours)) + ",");
                    sb.AppendLine("      \"observedRealSecondsToFull\": " + (info.FullObservedRealSeconds < 0 ? "null" : F(info.FullObservedRealSeconds)) + ",");
                    sb.AppendLine("      \"observedFullAtUtc\": " + J(info.FullObservedUtc));
                    sb.AppendLine(i < _probeHeroes.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"samples\": [");
                for (var i = 0; i < _probeSamples.Count; i++)
                {
                    var sample = _probeSamples[i];
                    sb.AppendLine("    {");
                    sb.AppendLine("      \"realUtc\": " + J(sample.RealUtc) + ",");
                    sb.AppendLine("      \"realSeconds\": " + F(sample.RealSeconds) + ",");
                    sb.AppendLine("      \"campaignHours\": " + F(sample.CampaignHours) + ",");
                    sb.AppendLine("      \"hourIndex\": " + sample.HourIndex + ",");
                    sb.AppendLine("      \"heroes\": {" + MapJson(sample.Heroes) + "},");
                    sb.AppendLine("      \"deltas\": {" + MapJson(sample.Deltas) + "}");
                    sb.AppendLine(i < _probeSamples.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ]");
                sb.AppendLine("}");
                File.WriteAllText(ProbeReportPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG PROBE] report write failed: " + ex.Message, showInGame: false);
            }
        }

        private static void WriteLoopReport()
        {
            try
            {
                BlacksmithItemAuthorshipService.WriteReport("blacksmith-loop");
                var now = DateTime.UtcNow;
                var hoursNow = ReadCampaignHours();
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"generatedUtc\": " + J(now.ToString("o")) + ",");
                sb.AppendLine("  \"source\": " + J(_source) + ",");
                sb.AppendLine("  \"mode\": \"loop\",");
                sb.AppendLine("  \"status\": " + J(_status) + ",");
                sb.AppendLine("  \"phase\": " + J(_phase.ToString()) + ",");
                sb.AppendLine("  \"lifecycleMode\": " + J(OperatorModeService.ModeKey(OperatorModeService.Mode)) + ",");
                sb.AppendLine("  \"lifecycleModeRule\": " + J(OperatorModeService.ModeRule(OperatorModeService.Mode)) + ",");
                sb.AppendLine("  \"autoTravelConsent\": " + AutoTravelConsentService.BuildReportJson() + ",");
                sb.AppendLine("  \"operatorPaused\": " + B(_operatorPaused) + ",");
                sb.AppendLine("  \"operatorPauseReason\": " + J(_operatorPauseReason) + ",");
                sb.AppendLine("  \"operatorPauseSeconds\": " + F(_operatorPaused && _operatorPauseStartedUtc != DateTime.MinValue ? (DateTime.UtcNow - _operatorPauseStartedUtc).TotalSeconds : 0d) + ",");
                sb.AppendLine("  \"detail\": " + J(_detail) + ",");
                sb.AppendLine("  \"startedUtc\": " + J(_startedUtc == default(DateTime) ? null : _startedUtc.ToString("o")) + ",");
                sb.AppendLine("  \"completedUtc\": " + J(_completedUtc == default(DateTime) ? null : _completedUtc.ToString("o")) + ",");
                sb.AppendLine("  \"settlement\": " + J(GameSessionState.CurrentSettlementName ?? _targetSettlementName) + ",");
                sb.AppendLine("  \"targetSettlement\": " + J(_targetSettlementName) + ",");
                sb.AppendLine("  \"waitMenu\": \"" + TownWaitMenuId + "\",");
                sb.AppendLine("  \"campaignHoursNow\": " + F(hoursNow) + ",");
                sb.AppendLine("  \"cycles\": " + _cycles + ",");
                sb.AppendLine("  \"totalActions\": " + _totalActions + ",");
                sb.AppendLine("  \"waitCount\": " + _waitCount + ",");
                sb.AppendLine("  \"lastRun\": " + J(_lastRunDetail) + ",");
                sb.AppendLine("  \"policy\": {");
                sb.AppendLine("    \"staminaLock\": " + _waitLockThreshold + ",");
                sb.AppendLine("    \"travelMode\": \"natural map travel is the default; no teleport; loop auto-travel only after auto-travel setting on (default off) and operator yes to the center-screen trait-style inquiry\",");
                sb.AppendLine("    \"tradeRule\": " + J(TownTradeService.Rule) + ",");
                sb.AppendLine("    \"restartRule\": \"currency management first: when no smeltable weapons exist, ask the operator for auto-travel to the next town and buy the most expensive affordable smeltable weapons (research-focus type first, including daggers, javelins and thrown weapons, all tiers); on every town visit sell trade goods only at the native red (HighProfit) price and never non-red; then spend every usable point of stamina down to the stamina lock; lowest-skill smiths refine hardwood into charcoal (multi-click grunt work) and smelt the highest-value weapons first; wait in the town wait menu (fast-forward) until the earliest smith reaches 100% stamina; stop the wait at once when a companion returns from a mission with usable stamina; resupply travel needs a smith who can act and waits at least 60 real seconds between resupply towns (town-hopping crash protection)\"");
                sb.AppendLine("  },");
                sb.AppendLine("  \"autopilot\": " + BlacksmithingAutopilotService.BuildReportJson() + ",");
                sb.AppendLine("  \"authorship\": {");
                sb.AppendLine("    \"report\": \"" + BlacksmithItemAuthorshipService.ReportFileName + "\",");
                sb.AppendLine("    \"ledger\": \"" + BlacksmithItemAuthorshipService.LedgerFileName + "\",");
                sb.AppendLine("    \"titleRule\": " + J(BlacksmithItemAuthorshipService.TitleRule) + ",");
                sb.AppendLine("    \"patchApplied\": " + B(BlacksmithItemAuthorshipPatches.IsApplied) + ",");
                sb.AppendLine("    \"authoredItems\": " + BlacksmithItemAuthorshipService.LastReportedItemCount + ",");
                sb.AppendLine("    \"heroCount\": " + BlacksmithItemAuthorshipService.LastReportedHeroCount);
                sb.AppendLine("  },");
                sb.AppendLine("  \"theory\": {");
                sb.AppendLine("    \"hourlyRecovery\": \"5 + round(craftingSkill * 0.025) plus perk bonus when the Stamina recovery perk is owned\",");
                sb.AppendLine("    \"maxStamina\": \"100 + round(craftingSkill * 0.5)\",");
                sb.AppendLine("    \"application\": \"once per in-game hour while the party is inside a settlement; no recovery on the campaign map\"");
                sb.AppendLine("  },");
                sb.AppendLine("  \"waits\": [");
                for (var i = 0; i < _waits.Count; i++)
                {
                    var w = _waits[i];
                    sb.AppendLine("    {");
                    sb.AppendLine("      \"index\": " + w.Index + ",");
                    sb.AppendLine("      \"startedUtc\": " + J(w.StartedUtc) + ",");
                    sb.AppendLine("      \"endedUtc\": " + J(w.EndedUtc) + ",");
                    sb.AppendLine("      \"startedCampaignHours\": " + F(w.StartedCampaignHours) + ",");
                    sb.AppendLine("      \"endedCampaignHours\": " + F(w.EndedCampaignHours) + ",");
                    sb.AppendLine("      \"hoursElapsed\": " + F(w.HoursElapsed) + ",");
                    sb.AppendLine("      \"realSeconds\": " + F(w.RealSeconds) + ",");
                    sb.AppendLine("      \"targetHours\": " + w.TargetHours + ",");
                    sb.AppendLine("      \"reason\": " + J(w.Reason) + ",");
                    sb.AppendLine("      \"startingStamina\": {" + MapJson(w.StartingStamina) + "},");
                    sb.AppendLine("      \"endingStamina\": {" + MapJson(w.EndingStamina) + "}");
                    sb.AppendLine(i < _waits.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"runs\": [");
                for (var i = 0; i < _runs.Count; i++)
                {
                    var r = _runs[i];
                    sb.AppendLine("    { \"index\": " + r.Index + ", \"atUtc\": " + J(r.AtUtc) + ", \"executed\": " + r.Executed + ", \"ok\": " + B(r.Ok) + ", \"detail\": " + J(r.Detail) + " }" + (i < _runs.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"resupplies\": [");
                for (var i = 0; i < _resupplies.Count; i++)
                {
                    var resupply = _resupplies[i];
                    sb.AppendLine("    {");
                    sb.AppendLine("      \"atUtc\": " + J(resupply.AtUtc) + ",");
                    sb.AppendLine("      \"settlement\": " + J(resupply.Settlement) + ",");
                    sb.AppendLine("      \"detail\": " + J(resupply.Detail) + ",");
                    sb.AppendLine("      \"bought\": [");
                    for (var b = 0; b < resupply.Bought.Count; b++)
                    {
                        sb.AppendLine("        " + J(resupply.Bought[b]) + (b < resupply.Bought.Count - 1 ? "," : string.Empty));
                    }

                    sb.AppendLine("      ]");
                    sb.AppendLine(i < _resupplies.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"travels\": [");
                for (var i = 0; i < _travels.Count; i++)
                {
                    var travel = _travels[i];
                    sb.AppendLine("    { \"atUtc\": " + J(travel.AtUtc) + ", \"target\": " + J(travel.Target) + ", \"method\": " + J(travel.Method) + ", \"detail\": " + J(travel.Detail) + " }" + (i < _travels.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ],");
                sb.AppendLine("  \"trades\": [");
                for (var i = 0; i < _trades.Count; i++)
                {
                    var trade = _trades[i];
                    sb.AppendLine("    {");
                    sb.AppendLine("      \"atUtc\": " + J(trade.AtUtc) + ",");
                    sb.AppendLine("      \"settlement\": " + J(trade.Settlement) + ",");
                    sb.AppendLine("      \"detail\": " + J(trade.Detail) + ",");
                    sb.AppendLine("      \"townGoldBefore\": " + trade.TownGoldBefore + ",");
                    sb.AppendLine("      \"townGoldAfter\": " + trade.TownGoldAfter + ",");
                    sb.AppendLine("      \"heroGoldBefore\": " + trade.HeroGoldBefore + ",");
                    sb.AppendLine("      \"heroGoldAfter\": " + trade.HeroGoldAfter + ",");
                    sb.AppendLine("      \"redCandidates\": " + trade.RedCandidates + ",");
                    sb.AppendLine("      \"soldUnits\": " + trade.SoldUnits + ",");
                    sb.AppendLine("      \"sold\": [");
                    for (var s = 0; s < trade.Sold.Count; s++)
                    {
                        sb.AppendLine("        " + J(trade.Sold[s]) + (s < trade.Sold.Count - 1 ? "," : string.Empty));
                    }

                    sb.AppendLine("      ],");
                    sb.AppendLine("      \"evaluated\": [");
                    for (var e = 0; e < trade.Evaluated.Count; e++)
                    {
                        var item = trade.Evaluated[e];
                        sb.AppendLine("        { \"itemId\": " + J(item.ItemId) + ", \"itemName\": " + J(item.ItemName) +
                            ", \"owned\": " + item.Owned + ", \"sellPrice\": " + item.SellPrice +
                            ", \"averagePrice\": " + item.AveragePrice + ", \"nativeProfitType\": " + J(item.NativeProfitType) +
                            ", \"nativeProfitTypeValue\": " + item.NativeProfitTypeValue + ", \"redPrice\": " + B(item.RedPrice) +
                            ", \"sold\": " + item.Sold + " }" + (e < trade.Evaluated.Count - 1 ? "," : string.Empty));
                    }

                    sb.AppendLine("      ]");
                    sb.AppendLine(i < _trades.Count - 1 ? "    }," : "    }");
                }

                sb.AppendLine("  ]");
                sb.AppendLine("}");
                File.WriteAllText(LoopReportPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG LOOP] report write failed: " + ex.Message, showInGame: false);
            }
        }

        private static string MapJson(Dictionary<string, int> map)
        {
            if (map == null || map.Count == 0)
            {
                return string.Empty;
            }

            var parts = new List<string>();
            foreach (var pair in map)
            {
                parts.Add(J(pair.Key) + ": " + pair.Value.ToString(CultureInfo.InvariantCulture));
            }

            return string.Join(", ", parts);
        }

        private static string J(string value)
        {
            if (value == null)
            {
                return "null";
            }

            return "\"" + value
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n") + "\"";
        }

        private static string F(double value)
        {
            return value.ToString("0.###", CultureInfo.InvariantCulture);
        }

        private static string B(bool value)
        {
            return value ? "true" : "false";
        }

        private sealed class HeroSample
        {
            public string Name { get; set; }
            public bool IsMainHero { get; set; }
            public int CraftingSkill { get; set; }
            public int Stamina { get; set; }
            public int MaxStamina { get; set; }
            public bool StaminaKnown { get; set; }
            public bool DoubleRefresh { get; set; }
            public bool StaminaPerkOwned { get; set; }
            public double StaminaPerkBonus { get; set; }
            public int NativeHourlyRate { get; set; }
            public int BaseHourlyRate { get; set; }
            public int FormulaHourlyRate { get; set; }
        }

        private sealed class HeroRunInfo
        {
            public string Name { get; set; }
            public bool IsMainHero { get; set; }
            public int CraftingSkill { get; set; }
            public int MaxStamina { get; set; }
            public int StaminaStart { get; set; }
            public bool StaminaKnown { get; set; }
            public bool DoubleRefresh { get; set; }
            public bool StaminaPerkOwned { get; set; }
            public double StaminaPerkBonus { get; set; }
            public int NativeHourlyRate { get; set; }
            public int BaseHourlyRate { get; set; }
            public int FormulaHourlyRate { get; set; }
            public float FullObservedHours { get; set; } = -1f;
            public float FullObservedRealSeconds { get; set; } = -1f;
            public string FullObservedUtc { get; set; }
        }

        private sealed class ProbeSample
        {
            public string RealUtc { get; set; }
            public float RealSeconds { get; set; }
            public float CampaignHours { get; set; }
            public int HourIndex { get; set; }
            public Dictionary<string, int> Heroes { get; } = new Dictionary<string, int>(StringComparer.Ordinal);
            public Dictionary<string, int> Deltas { get; } = new Dictionary<string, int>(StringComparer.Ordinal);
        }

        private sealed class ResupplyRecord
        {
            public string AtUtc { get; set; }
            public string Settlement { get; set; }
            public string Detail { get; set; }
            public List<string> Bought { get; } = new List<string>();
        }

        private sealed class WaitRecord
        {
            public int Index { get; set; }
            public string StartedUtc { get; set; }
            public string EndedUtc { get; set; }
            public float StartedCampaignHours { get; set; }
            public float EndedCampaignHours { get; set; }
            public float HoursElapsed { get; set; }
            public float RealSeconds { get; set; }
            public int TargetHours { get; set; }
            public string Reason { get; set; }
            public Dictionary<string, int> StartingStamina { get; set; } = new Dictionary<string, int>(StringComparer.Ordinal);
            public Dictionary<string, int> EndingStamina { get; } = new Dictionary<string, int>(StringComparer.Ordinal);
        }

        private sealed class RunRecord
        {
            public int Index { get; set; }
            public string AtUtc { get; set; }
            public int Executed { get; set; }
            public bool Ok { get; set; }
            public string Detail { get; set; }
        }

        private sealed class TravelRecord
        {
            public string AtUtc { get; set; }
            public string Target { get; set; }
            public string Method { get; set; }
            public string Detail { get; set; }
        }
    }
}
