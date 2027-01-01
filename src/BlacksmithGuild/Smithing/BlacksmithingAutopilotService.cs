using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Library;

namespace BlacksmithGuild.Smithing
{
    /// <summary>
    /// Coded blacksmithing continuation (Strangler replacement for agentic loop restarts).
    ///
    /// The blacksmithing loop lives across many towns and many lifecycles (save, clean quit,
    /// ForgeReload relaunch, resume, a transient non-town screen). This service turns
    /// "start the loop again" into deterministic code:
    ///   - Arming: the loop is armed when it is started in code (Smithing.cmd start ->
    ///     RunBlacksmithingLoopNow) and disarmed when the operator aborts explicitly
    ///     (AbortBlacksmithingLoopNow). The armed flag is persisted to
    ///     BlacksmithGuild_BlacksmithingAutopilot.json, so it survives a close and relaunch.
    ///   - Continuation: on every campaign tick, while armed and not running, the autopilot
    ///     restarts the loop after the finish cooldown, when the game has been on a stable safe
    ///     surface for at least SafeSurfaceSettleMs (campaign map, or the town menu of a
    ///     friendly town), the operator is not in an in-progress screen, and the focus rule
    ///     allows it: Bannerlord unfocused (the operator is on another screen or app), or
    ///     Bannerlord focused with at least 3000 ms of system input idle.
    ///
    /// Operator-first: the service never opens, closes, or forces a screen. It never starts the
    /// loop over an operator screen, map menu, conversation, trade, smithy, battle, or mission.
    /// The loop itself still yields at once when the operator takes over.
    /// </summary>
    public static class BlacksmithingAutopilotService
    {
        public const string FileName = "BlacksmithGuild_BlacksmithingAutopilot.json";
        public const string Schema = "tbg.blacksmithing-autopilot/v1";
        public const string AutopilotSource = "BlacksmithingAutopilot";

        private const int OperatorYieldCooldownMs = 15000;
        private const int BlockedCooldownMs = 10000;
        private const int CompleteCooldownMs = 600000;
        private const int DefaultCooldownMs = 10000;
        private const int SafeSurfaceSettleMs = 4000;
        private const int TickIntervalMs = 500;
        private const int OperatorIdleThresholdMs = 3000;
        private const int HistoryLimit = 12;

        [StructLayout(LayoutKind.Sequential)]
        private struct LASTINPUTINFO
        {
            public uint cbSize;
            public uint dwTime;
        }

        [DllImport("user32.dll")]
        private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);

        private static bool _loaded;
        private static bool _armed;
        private static string _armedSource = string.Empty;
        private static DateTime _armedUtc = DateTime.MinValue;
        private static DateTime _lastLoopStartedUtc = DateTime.MinValue;
        private static DateTime _lastLoopFinishedUtc = DateTime.MinValue;
        private static string _lastLoopStatus = string.Empty;
        private static string _lastLoopDetail = string.Empty;
        private static DateTime _lastDecisionUtc = DateTime.MinValue;
        private static string _lastDecision = "none";
        private static string _lastDecisionReason = "not_evaluated";
        private static int _autoStarts;
        private static int _operatorYields;
        private static DateTime _safeSinceUtc = DateTime.MinValue;
        private static DateTime _lastTickUtc = DateTime.MinValue;
        private static string _surfaceReason = "not_evaluated";
        private static bool _gameForeground;
        private static long _systemIdleMs = -1;
        private static bool _operatorInputActive;
        private static string _lastWrittenSignature = string.Empty;
        private static readonly List<string> _history = new List<string>();

        public static bool IsArmed
        {
            get
            {
                EnsureLoaded();
                return _armed;
            }
        }

        public static int AutoStarts => _autoStarts;

        public static string ReportPath => Path.Combine(BasePath.Name, FileName);

        /// <summary>Called when the loop starts (any source). Arms the autopilot and persists the flag.</summary>
        public static void OnLoopStarted(string source)
        {
            try
            {
                EnsureLoaded();
                _lastLoopStartedUtc = DateTime.UtcNow;
                _safeSinceUtc = DateTime.MinValue;
                if (!_armed || !string.Equals(_armedSource, source, StringComparison.Ordinal))
                {
                    _armed = true;
                    _armedSource = source ?? "unknown";
                    _armedUtc = DateTime.UtcNow;
                }

                WriteReport();
                DebugLogger.Test("[TBG AUTOPILOT] armed source=" + _armedSource, showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG AUTOPILOT] arm failed: " + ex.Message, showInGame: false);
            }
        }

        /// <summary>Called by AbortBlacksmithingLoopNow: an explicit abort disarms the autopilot.</summary>
        public static void OnManualAbort(string source)
        {
            try
            {
                EnsureLoaded();
                if (_armed)
                {
                    _armed = false;
                    _lastDecision = "disarmed";
                    _lastDecisionReason = "abort by " + (source ?? "unknown");
                    _lastDecisionUtc = DateTime.UtcNow;
                    AddHistory(_lastDecision, _lastDecisionReason);
                }

                WriteReport();
                DebugLogger.Test("[TBG AUTOPILOT] disarmed by " + (source ?? "unknown"), showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG AUTOPILOT] disarm failed: " + ex.Message, showInGame: false);
            }
        }

        /// <summary>Called from FinishLoop: records the loop result and starts the restart cooldown.</summary>
        public static void OnLoopFinished(string status, string detail)
        {
            try
            {
                EnsureLoaded();
                _lastLoopFinishedUtc = DateTime.UtcNow;
                _lastLoopStatus = status ?? string.Empty;
                _lastLoopDetail = detail ?? string.Empty;
                _safeSinceUtc = DateTime.MinValue;
                if (string.Equals(status, "Aborted", StringComparison.OrdinalIgnoreCase))
                {
                    _operatorYields++;
                }

                WriteReport();
                DebugLogger.Test(
                    "[TBG AUTOPILOT] loop finished status=" + _lastLoopStatus + " armed=" + _armed +
                    " cooldownMs=" + GetCooldownMs(_lastLoopStatus),
                    showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG AUTOPILOT] finish hook failed: " + ex.Message, showInGame: false);
            }
        }

        /// <summary>Driven every campaign tick from SubModule. Restarts the armed loop in code.</summary>
        public static void OnRealtimeTick()
        {
            try
            {
                EnsureLoaded();
                if (!_armed)
                {
                    WriteReportIfChanged();
                    return;
                }

                var now = DateTime.UtcNow;
                if ((now - _lastTickUtc).TotalMilliseconds < TickIntervalMs)
                {
                    return;
                }

                _lastTickUtc = now;

                if (BlacksmithingStaminaLoopService.IsRunning)
                {
                    _surfaceReason = "loop_running";
                    _safeSinceUtc = DateTime.MinValue;
                    WriteReportIfChanged();
                    return;
                }

                if (!IsSafeSurface(out var surfaceReason))
                {
                    _surfaceReason = surfaceReason ?? "unsafe_surface";
                    _safeSinceUtc = DateTime.MinValue;
                    _lastDecision = "hold";
                    _lastDecisionReason = "surface: " + _surfaceReason;
                    WriteReportIfChanged();
                    return;
                }

                _surfaceReason = "safe";
                if (_safeSinceUtc == DateTime.MinValue)
                {
                    _safeSinceUtc = now;
                }

                var presence = OperatorModeService.GetSnapshot();
                _gameForeground = presence.GameForeground;
                _systemIdleMs = presence.SystemIdleMs;
                _operatorInputActive = presence.OperatorInputActive;
                // Auto mode auto-traverses only while Bannerlord is unfocused. Tandem mode
                // may auto-iterate at a settlement while the operator is present, but never travels.
                var focusAllowed = !_operatorInputActive
                    && (presence.Mode == LifecycleMode.Tandem || !presence.GameForeground);
                if (!focusAllowed)
                {
                    _lastDecision = "hold";
                    _lastDecisionReason = presence.GameForeground && presence.Mode == LifecycleMode.AutoTraverse
                        ? "operator_present_auto_mode_waits_for_operator_travel idleMs=" + _systemIdleMs
                        : "operator_active_in_foreground idleMs=" + _systemIdleMs
                            + " mode=" + OperatorModeService.ModeKey(presence.Mode);
                    WriteReportIfChanged();
                    return;
                }

                var cooldownMs = GetCooldownMs(_lastLoopStatus);
                if (_lastLoopFinishedUtc != DateTime.MinValue
                    && (now - _lastLoopFinishedUtc).TotalMilliseconds < cooldownMs)
                {
                    _lastDecision = "hold";
                    _lastDecisionReason = "cooldown after " + _lastLoopStatus;
                    WriteReportIfChanged();
                    return;
                }

                if ((now - _safeSinceUtc).TotalMilliseconds < SafeSurfaceSettleMs)
                {
                    _lastDecision = "hold";
                    _lastDecisionReason = "settling_safe_surface";
                    WriteReportIfChanged();
                    return;
                }

                var started = BlacksmithingStaminaLoopService.StartLoopNow(source: AutopilotSource);
                _lastDecisionUtc = now;
                if (started)
                {
                    _autoStarts++;
                    _lastDecision = "started";
                    _lastDecisionReason = "armed; safe surface; focus allowed (" +
                        (_gameForeground ? "foreground idleMs=" + _systemIdleMs : "game_unfocused") + ")";
                    AddHistory(_lastDecision, _lastDecisionReason);
                    WriteReport();
                    DebugLogger.Test(
                        "[TBG AUTOPILOT] auto-start #" + _autoStarts + " reason=" + _lastDecisionReason,
                        showInGame: false);
                }
                else
                {
                    _lastDecision = "hold";
                    _lastDecisionReason = "start_failed: " +
                        (BlacksmithingStaminaLoopService.LastFailReason ?? "unknown");
                    WriteReportIfChanged();
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG AUTOPILOT] tick failed: " + ex.Message, showInGame: false);
            }
        }

        /// <summary>Compact JSON block for the loop report (BlacksmithGuild_BlacksmithingLoop.json).</summary>
        public static string BuildReportJson()
        {
            EnsureLoaded();
            return "{" +
                "\"armed\": " + B(_armed) + ", " +
                "\"source\": " + J(_armedSource) + ", " +
                "\"autoStarts\": " + _autoStarts + ", " +
                "\"operatorYields\": " + _operatorYields + ", " +
                "\"lifecycleMode\": " + J(OperatorModeService.ModeKey(OperatorModeService.Mode)) + ", " +
                "\"operatorInputActive\": " + B(_operatorInputActive) + ", " +
                "\"lastDecision\": " + J(_lastDecision) + ", " +
                "\"lastDecisionReason\": " + J(_lastDecisionReason) + ", " +
                "\"safeSurfaceReason\": " + J(_surfaceReason) + ", " +
                "\"gameForeground\": " + B(_gameForeground) + ", " +
                "\"systemIdleMs\": " + _systemIdleMs.ToString(CultureInfo.InvariantCulture) + ", " +
                "\"rule\": " + J("coded continuation: tandem mode iterates at settlements the operator visits and never travels; auto mode auto-traverses only while Bannerlord is unfocused; explicit abort disarms it") +
                "}";
        }

        private static void EnsureLoaded()
        {
            if (_loaded)
            {
                return;
            }

            _loaded = true;
            try
            {
                var path = ReportPath;
                if (!File.Exists(path))
                {
                    return;
                }

                var text = File.ReadAllText(path);
                _armed = Regex.IsMatch(text, "\"armed\"\\s*:\\s*true", RegexOptions.IgnoreCase);
                _armedSource = ReadString(text, "armedSource");
                _armedUtc = ReadDate(text, "armedUtc");
                DebugLogger.Test(
                    "[TBG AUTOPILOT] loaded armed=" + _armed + " source=" + _armedSource,
                    showInGame: false);
            }
            catch (Exception ex)
            {
                _armed = false;
                DebugLogger.Test("[TBG AUTOPILOT] load failed: " + ex.Message, showInGame: false);
            }
        }

        private static bool IsSafeSurface(out string reason)
        {
            reason = null;
            if (Campaign.Current == null)
            {
                reason = "campaign_unavailable";
                return false;
            }

            if (!GameSessionState.IsCampaignLoaded || !GameSessionState.IsMainHeroReady)
            {
                reason = "campaign_not_ready";
                return false;
            }

            if (GameSessionState.IsMissionActiveForTrace())
            {
                reason = "mission_active";
                return false;
            }

            var snap = GameSessionState.LatestGameplaySurface;
            if (snap != null
                && (snap.IsConversation || snap.IsTournament || snap.IsBattle || snap.IsSmithing || snap.IsTrading))
            {
                reason = "operator_in_progress";
                return false;
            }

            var party = MobileParty.MainParty;
            if (party == null)
            {
                reason = "party_unavailable";
                return false;
            }

            if (party.CurrentSettlement != null)
            {
                // Inside a town, MapState.AtMenu is true for the town menu itself. The
                // friendly town menu (town / town_outside) is the safe surface; any other
                // settlement menu is an operator screen.
                var settlement = party.CurrentSettlement;
                if (!settlement.IsTown)
                {
                    reason = "non_town_settlement";
                    return false;
                }

                // The open town menu is reported by the active map menu id (town or the
                // hostile gate menu town_outside) while MapState.AtMenu is true. Do not use
                // IsSettlementMenuReady here: it is false while a town interior is loaded,
                // even when the town menu is open after a resume.
                var menuId = GameSessionState.SettlementMenuId ?? string.Empty;
                var townMenuId = string.Equals(menuId, "town", StringComparison.Ordinal)
                    || string.Equals(menuId, "town_outside", StringComparison.Ordinal);
                if (!townMenuId || !GameSessionState.IsMapMenuOpen)
                {
                    reason = "town_menu_not_open:" + (menuId.Length == 0 ? "none" : menuId);
                    return false;
                }

                if (!GameSessionState.IsCampaignMapReady)
                {
                    reason = "campaign_map_state_not_active";
                    return false;
                }

                return true;
            }

            if (!GameSessionState.IsCampaignMapReady || !GameSessionState.IsCampaignMapSurfaceOpen)
            {
                reason = "campaign_map_not_ready";
                return false;
            }

            if (GameSessionState.IsMapMenuOpen)
            {
                // The siege arrival menu (join_siege_event) and the looted-village arrival
                // menu (village_looted) are game arrival screens. The loop leaves them in code
                // and goes to a friendly town, so both are safe surfaces to arm and continue
                // from. Any other map menu is the operator's and is never touched.
                var currentMenuId = TownTargetGuard.CurrentMapMenuId();
                if (TownTargetGuard.IsSiegeArrivalMenu(currentMenuId)
                    || TownTargetGuard.IsLootedVillageMenu(currentMenuId))
                {
                    return true;
                }

                reason = "map_menu_open";
                return false;
            }

            return true;
        }

        private static int GetCooldownMs(string status)
        {
            if (string.Equals(status, "Aborted", StringComparison.OrdinalIgnoreCase))
            {
                return OperatorYieldCooldownMs;
            }

            if (string.Equals(status, "Blocked", StringComparison.OrdinalIgnoreCase))
            {
                return BlockedCooldownMs;
            }

            if (string.Equals(status, "Complete", StringComparison.OrdinalIgnoreCase))
            {
                return CompleteCooldownMs;
            }

            return DefaultCooldownMs;
        }

        private static bool IsGameForeground()
        {
            try
            {
                var fg = GetForegroundWindow();
                if (fg == IntPtr.Zero)
                {
                    return false;
                }

                GetWindowThreadProcessId(fg, out var pid);
                return pid == (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
            }
            catch
            {
                return false;
            }
        }

        private static long ReadSystemIdleMs()
        {
            try
            {
                var info = new LASTINPUTINFO
                {
                    cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO)),
                    dwTime = 0
                };
                if (!GetLastInputInfo(ref info))
                {
                    return -1;
                }

                return unchecked((uint)Environment.TickCount - info.dwTime);
            }
            catch
            {
                return -1;
            }
        }

        private static void AddHistory(string decision, string reason)
        {
            _history.Insert(0, "{\"atUtc\": " + J(DateTime.UtcNow.ToString("o")) +
                ", \"decision\": " + J(decision) + ", \"reason\": " + J(reason) + "}");
            while (_history.Count > HistoryLimit)
            {
                _history.RemoveAt(_history.Count - 1);
            }
        }

        private static string ComputeSignature()
        {
            return _armed.ToString() + "|" + _lastDecision + "|" + _lastDecisionReason + "|" +
                _surfaceReason + "|" + _gameForeground.ToString() + "|" + _systemIdleMs + "|" +
                _operatorInputActive.ToString() + "|" + OperatorModeService.ModeKey(OperatorModeService.Mode) + "|" +
                _autoStarts + "|" + _operatorYields + "|" +
                (BlacksmithingStaminaLoopService.IsRunning ? "1" : "0");
        }

        private static void WriteReportIfChanged()
        {
            if (string.Equals(ComputeSignature(), _lastWrittenSignature, StringComparison.Ordinal))
            {
                return;
            }

            WriteReport();
        }

        private static void WriteReport()
        {
            try
            {
                var now = DateTime.UtcNow;
                var cooldownMs = GetCooldownMs(_lastLoopStatus);
                var sinceFinishMs = _lastLoopFinishedUtc == DateTime.MinValue
                    ? -1d
                    : (now - _lastLoopFinishedUtc).TotalMilliseconds;
                var remaining = sinceFinishMs < 0 ? 0 : (long)Math.Max(0, cooldownMs - sinceFinishMs);
                var safeSeconds = _safeSinceUtc == DateTime.MinValue
                    ? 0d
                    : (now - _safeSinceUtc).TotalSeconds;

                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": " + J(Schema) + ",");
                sb.AppendLine("  \"updatedUtc\": " + J(now.ToString("o")) + ",");
                sb.AppendLine("  \"armed\": " + B(_armed) + ",");
                sb.AppendLine("  \"armedSource\": " + J(_armedSource) + ",");
                sb.AppendLine("  \"armedUtc\": " + (DateJson(_armedUtc)) + ",");
                sb.AppendLine("  \"autoStarts\": " + _autoStarts + ",");
                sb.AppendLine("  \"operatorYields\": " + _operatorYields + ",");
                sb.AppendLine("  \"lifecycleMode\": " + J(OperatorModeService.ModeKey(OperatorModeService.Mode)) + ",");
                sb.AppendLine("  \"lifecycleModeRule\": " + J(OperatorModeService.ModeRule(OperatorModeService.Mode)) + ",");
                sb.AppendLine("  \"operatorInputActive\": " + B(_operatorInputActive) + ",");
                sb.AppendLine("  \"loopRunning\": " + B(BlacksmithingStaminaLoopService.IsRunning) + ",");
                sb.AppendLine("  \"lastDecision\": " + J(_lastDecision) + ",");
                sb.AppendLine("  \"lastDecisionReason\": " + J(_lastDecisionReason) + ",");
                sb.AppendLine("  \"lastDecisionUtc\": " + DateJson(_lastDecisionUtc) + ",");
                sb.AppendLine("  \"lastLoopStartedUtc\": " + DateJson(_lastLoopStartedUtc) + ",");
                sb.AppendLine("  \"lastLoopFinishedUtc\": " + DateJson(_lastLoopFinishedUtc) + ",");
                sb.AppendLine("  \"lastLoopStatus\": " + J(_lastLoopStatus) + ",");
                sb.AppendLine("  \"lastLoopDetail\": " + J(_lastLoopDetail) + ",");
                sb.AppendLine("  \"gameForeground\": " + B(_gameForeground) + ",");
                sb.AppendLine("  \"systemIdleMs\": " + _systemIdleMs.ToString(CultureInfo.InvariantCulture) + ",");
                sb.AppendLine("  \"safeSurface\": " + B(string.Equals(_surfaceReason, "safe", StringComparison.Ordinal)) + ",");
                sb.AppendLine("  \"safeSurfaceReason\": " + J(_surfaceReason) + ",");
                sb.AppendLine("  \"safeSurfaceSeconds\": " + safeSeconds.ToString("0.##", CultureInfo.InvariantCulture) + ",");
                sb.AppendLine("  \"cooldownMs\": " + cooldownMs + ",");
                sb.AppendLine("  \"cooldownRemainingMs\": " + remaining + ",");
                sb.AppendLine("  \"operatorIdleThresholdMs\": " + OperatorIdleThresholdMs + ",");
                sb.AppendLine("  \"safeSurfaceSettleMs\": " + SafeSurfaceSettleMs + ",");
                sb.AppendLine("  \"autopilotSource\": " + J(AutopilotSource) + ",");
                sb.AppendLine("  \"rule\": " + J("Armed loop pauses on operator input and resumes after 3000 ms idle on a safe surface; mode auto traverses while absent, mode tandem iterates only at settlements the operator visits; explicit abort disarms.") + ",");
                sb.AppendLine("  \"history\": [");
                for (var i = 0; i < _history.Count; i++)
                {
                    sb.AppendLine("    " + _history[i] + (i < _history.Count - 1 ? "," : string.Empty));
                }

                sb.AppendLine("  ]");
                sb.AppendLine("}");
                var path = ReportPath;
                var dir = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
                _lastWrittenSignature = ComputeSignature();
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG AUTOPILOT] report write failed: " + ex.Message, showInGame: false);
            }
        }

        private static string ReadString(string text, string name)
        {
            var match = Regex.Match(text, "\"" + name + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
            return match.Success ? Regex.Unescape(match.Groups[1].Value) : string.Empty;
        }

        private static DateTime ReadDate(string text, string name)
        {
            var raw = ReadString(text, name);
            if (DateTime.TryParse(raw, CultureInfo.InvariantCulture,
                    DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var parsed))
            {
                return parsed;
            }

            return DateTime.MinValue;
        }

        private static string DateJson(DateTime value)
        {
            return value == DateTime.MinValue ? "null" : J(value.ToUniversalTime().ToString("o"));
        }

        private static string B(bool value)
        {
            return value ? "true" : "false";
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
    }
}
