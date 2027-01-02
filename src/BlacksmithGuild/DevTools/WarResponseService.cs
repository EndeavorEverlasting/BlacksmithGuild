using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.MapEvents;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Autonomous war-response life cycle (deterministic, code only):
    /// - Detects enemy sieges of owned towns/castles (Settlement.IsUnderSiege / SiegeEvent)
    ///   and raids of owned villages (MapEvent.IsRaid at the village).
    /// - This is a critical emergency path. It never teleports. It asks the operator in the
    ///   center trait-style inquiry whether to auto-travel; only an affirmative answer (with
    ///   the auto-travel setting explicitly on, default off) starts native map travel to the settlement.
    ///   Then it uses the native menu options: defender side ("Break in to help the defenders")
    ///   in join_siege_event for an owned siege, or the encounter attack option for raiders.
    /// - The battle itself is handled by BattleOrderService (arrangement + advance orders).
    /// Toggle: tbg.war_response on|off|toggle|status (native console), or DevToolsConfig.
    /// </summary>
    public static class WarResponseService
    {
        public const string NativeConsoleToggleCommand = "tbg.war_response";
        public const string ResultFileName = "BlacksmithGuild_WarResponse.json";

        private const int IdleThresholdMs = 3000;
        private const int TickIntervalMs = 1000;
        private const int AttemptIntervalMs = 1200;
        private const int TravelTimeoutMs = 30000;
        private const int RetryCooldownMs = 60000;

        private static DateTime _lastTickUtc = DateTime.MinValue;
        private static Settlement _target;
        private static string _targetType;
        private static string _phase = "idle";
        private static DateTime _travelStartedUtc = DateTime.MinValue;
        private static DateTime _lastAttemptUtc = DateTime.MinValue;
        private static string _cooldownSettlementId;
        private static DateTime _cooldownUntilUtc = DateTime.MinValue;
        private static string _detail = "idle";
        private static string _buildQueueVisitSettlementId;
        private static readonly List<string> _events = new List<string>();
        private static readonly List<string> _lastThreats = new List<string>();

        public static bool Enabled => DevToolsConfig.WarResponseEnabled;
        public static string Phase => _phase;

        [CommandLineFunctionality.CommandLineArgumentFunction("war_response", "tbg")]
        public static string WarResponseNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0
                ? "status"
                : (arguments[0] ?? string.Empty).Trim().ToLowerInvariant();
            if (action.Length == 0)
            {
                action = "status";
            }

            if (action == "on" || action == "start" || action == "1")
            {
                DevToolsConfig.WarResponseEnabled = true;
                Record("on");
                return "tbg.war_response: on (owned sieges and village raids are handled)";
            }

            if (action == "off" || action == "stop" || action == "0")
            {
                DevToolsConfig.WarResponseEnabled = false;
                ResetTarget("off");
                Record("off");
                return "tbg.war_response: off";
            }

            if (action == "toggle")
            {
                DevToolsConfig.WarResponseEnabled = !DevToolsConfig.WarResponseEnabled;
                if (!DevToolsConfig.WarResponseEnabled)
                {
                    ResetTarget("toggle_off");
                }

                Record("toggle");
                return "tbg.war_response: " + (DevToolsConfig.WarResponseEnabled ? "on" : "off");
            }

            return "tbg.war_response: " + (DevToolsConfig.WarResponseEnabled ? "on" : "off")
                + ", phase " + _phase
                + (TargetName() == null ? string.Empty : ", target " + TargetName())
                + " (" + _detail + ")";
        }

        public static void OnRealtimeTick()
        {
            var now = DateTime.UtcNow;
            if ((now - _lastTickUtc).TotalMilliseconds < TickIntervalMs)
            {
                return;
            }

            _lastTickUtc = now;

            try
            {
                if (!DevToolsConfig.WarResponseEnabled)
                {
                    return;
                }

                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return;
                }

                if (GameSessionState.IsMissionActiveForTrace())
                {
                    return;
                }

                if (PartyRescueService.HasActiveRescue)
                {
                    return;
                }

                // One travel life cycle at a time: while the blacksmith loop is running or
                // armed (town traversal, trading, smithing), war response waits and never
                // fights it for the main party. It resumes when the loop is off.
                if (BlacksmithGuild.Smithing.BlacksmithingStaminaLoopService.IsRunning
                    || BlacksmithGuild.Smithing.BlacksmithingAutopilotService.IsArmed)
                {
                    return;
                }

                if (MapTransitionGuard.ShouldDeferHeavyCampaignTouch())
                {
                    return;
                }

                // Critical emergency: allowed in tandem too, but only while the operator is idle
                // or absent. It never takes the party away during active operator input, and
                // every move still requires the auto-travel setting + center inquiry answer.
                if (!OperatorGateOpen(out _))
                {
                    return;
                }

                Tick(now);
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG WAR] tick failed: " + ex.Message, showInGame: false);
            }
        }

        private static void Tick(DateTime now)
        {
            var party = MobileParty.MainParty;
            var menuId = TownTargetGuard.CurrentMapMenuId();

            if (menuId != null)
            {
                // A menu can stay open after the threat ends (for example the village menu
                // after a raid event is finalized). Drop the stale target so it never
                // draws the party back to that settlement.
                if (_target != null && !StillThreatened(_target, _targetType))
                {
                    RecordEvent("threat_ended:" + _targetType + ":" + SafeName(_target) + " while at menu " + menuId);
                    ResetTarget("threat ended while at settlement menu");
                }

                if (TownTargetGuard.IsSiegeArrivalMenu(menuId))
                {
                    var besiegedOwn = FindOwnBesiegedSettlement();
                    if (besiegedOwn != null && TownTargetGuard.TryChooseDefenderSide(out var defenderDetail))
                    {
                        RecordEvent("joined_siege_defense:" + SafeName(besiegedOwn) + " " + defenderDetail);
                        ResetTarget("defending " + SafeName(besiegedOwn));
                        return;
                    }

                    if (TownTargetGuard.TryDismissSiegeArrivalMenu(out var leaveDetail))
                    {
                        RecordEvent("left_siege_arrival_menu: " + leaveDetail);
                        ResetTarget("left siege arrival menu");
                        return;
                    }

                    return;
                }

                if (_target != null
                    && string.Equals(_targetType, "raid", StringComparison.OrdinalIgnoreCase)
                    && menuId.IndexOf("encounter", StringComparison.OrdinalIgnoreCase) >= 0
                    && BattleStartService.TryStartEncounterAttack(out var attackDetail, out _))
                {
                    RecordEvent("attacked_raiders:" + SafeName(_target) + " " + attackDetail);
                    ResetTarget("attacking raiders at " + SafeName(_target));
                    return;
                }

                if (string.Equals(menuId, "town", StringComparison.Ordinal)
                    && party.CurrentSettlement != null
                    && !string.Equals(_buildQueueVisitSettlementId, party.CurrentSettlement.StringId, StringComparison.Ordinal))
                {
                    // Visiting the settlement: configure its build queue and daily default too.
                    _buildQueueVisitSettlementId = party.CurrentSettlement.StringId;
                    try
                    {
                        SettlementBuildQueueService.TryConfigureOnVisit(party.CurrentSettlement, "war-response", out _);
                    }
                    catch (Exception ex)
                    {
                        DebugLogger.Test("[TBG WAR] build queue visit failed: " + ex.Message, showInGame: false);
                    }

                    return;
                }

                // Any other map menu belongs to the operator.
                return;
            }

            _buildQueueVisitSettlementId = null;

            if (_target == null)
            {
                var threat = FindThreat(now);
                if (threat == null)
                {
                    _phase = "idle";
                    _detail = "no owned settlement under siege or raid";
                    return;
                }

                _target = threat.Value.Settlement;
                _targetType = threat.Value.Type;
                _phase = "traveling";
                _travelStartedUtc = now;
                _lastAttemptUtc = DateTime.MinValue;
                _detail = "responding to " + _targetType + " at " + SafeName(_target);
                RecordEvent("detected:" + _targetType + ":" + SafeName(_target));
                DebugLogger.Test("[TBG WAR] " + _detail, showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("War Response", _detail + "."));
                return;
            }

            if (!StillThreatened(_target, _targetType))
            {
                RecordEvent("threat_ended:" + _targetType + ":" + SafeName(_target));
                ResetTarget("threat ended");
                return;
            }

            if (party.CurrentSettlement == _target)
            {
                // Arrived; the game opens the arrival menu on the next tick and the menu
                // branch above chooses defense or attack.
                return;
            }

            if ((now - _travelStartedUtc).TotalMilliseconds > TravelTimeoutMs)
            {
                var timeoutName = SafeName(_target);
                var timeoutId = _target.StringId;
                RecordEvent("travel_timeout:" + timeoutName);
                SuppressSettlement(timeoutId, now);
                ResetTarget("travel to " + timeoutName + " timed out");
                return;
            }

            if ((now - _lastAttemptUtc).TotalMilliseconds < AttemptIntervalMs)
            {
                return;
            }

            _lastAttemptUtc = now;
            var consent = AutoTravelConsentService.RequestAutoTravel(
                _target,
                "war_response",
                criticalEmergency: true,
                out var consentDetail);
            if (consent == AutoTravelConsentDecision.AwaitingOperator)
            {
                if (!string.Equals(_phase, "awaiting_operator", StringComparison.OrdinalIgnoreCase))
                {
                    _phase = "awaiting_operator";
                    RecordEvent("auto_travel_choice:" + SafeName(_target));
                }

                _travelStartedUtc = now;
                _detail = "waiting for operator auto-travel choice for " + SafeName(_target);
                return;
            }

            if (consent != AutoTravelConsentDecision.Approved)
            {
                var skipReason = consentDetail ?? "auto-travel not approved";
                RecordEvent("auto_travel_skipped:" + SafeName(_target) + ":" + consent);
                SuppressSettlement(_target.StringId, now);
                ResetTarget(skipReason);
                return;
            }

            _phase = "traveling";
            if (AutoTravelService.TryStartTravelToSettlement(_target, "war_response", out var travelDetail, null, operatorApproved: true))
            {
                _detail = "operator-approved auto-travel to " + SafeName(_target);
                try
                {
                    CampaignClockResumeHelper.EnsureClockRunning("war_response");
                }
                catch
                {
                }
            }
            else
            {
                _detail = "travel attempt: " + (travelDetail ?? AutoTravelService.LastFailReason ?? "unknown");
            }
        }

        private static void ResetTarget(string detail)
        {
            AutoTravelConsentService.CancelPending("war_response", detail ?? "war response reset");
            _target = null;
            _targetType = null;
            _phase = "idle";
            _detail = detail ?? "idle";
            WriteReport();
        }

        private static void Record(string action)
        {
            _detail = action;
            WriteReport();
        }

        private static void RecordEvent(string text)
        {
            _events.Add(DateTime.UtcNow.ToString("o") + " " + text);
            if (_events.Count > 30)
            {
                _events.RemoveAt(0);
            }

            _detail = text;
            WriteReport();
        }

        private static bool StillThreatened(Settlement settlement, string type)
        {
            if (settlement == null)
            {
                return false;
            }

            if (string.Equals(type, "siege", StringComparison.OrdinalIgnoreCase))
            {
                return TownTargetGuard.IsBesieged(settlement);
            }

            return FindRaidEvent(settlement) != null;
        }

        private static bool IsLiveRaid(MapEvent mapEvent)
        {
            try
            {
                return mapEvent != null
                    && mapEvent.IsRaid
                    && !mapEvent.IsFinalized
                    && mapEvent.State != MapEventState.WaitingRemoval;
            }
            catch
            {
                return false;
            }
        }

        private static void SuppressSettlement(string settlementId, DateTime now)
        {
            if (string.IsNullOrEmpty(settlementId))
            {
                return;
            }

            _cooldownSettlementId = settlementId;
            _cooldownUntilUtc = now.AddMilliseconds(RetryCooldownMs);
        }

        private static bool IsCoolingDown(Settlement settlement, DateTime now)
        {
            return settlement != null
                && !string.IsNullOrEmpty(_cooldownSettlementId)
                && string.Equals(settlement.StringId, _cooldownSettlementId, StringComparison.Ordinal)
                && now < _cooldownUntilUtc;
        }

        private struct ThreatInfo
        {
            public Settlement Settlement;
            public string Type;
        }

        private static ThreatInfo? FindThreat(DateTime now)
        {
            _lastThreats.Clear();
            ThreatInfo? raid = null;
            ThreatInfo? siege = null;

            try
            {
                foreach (var settlement in Settlement.All)
                {
                    if (settlement == null || !IsOwnedByPlayerFaction(settlement) || IsCoolingDown(settlement, now))
                    {
                        continue;
                    }

                    if (settlement.IsFortification && TownTargetGuard.IsBesieged(settlement))
                    {
                        _lastThreats.Add("siege:" + SafeName(settlement));
                        if (siege == null)
                        {
                            siege = new ThreatInfo { Settlement = settlement, Type = "siege" };
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG WAR] siege scan failed: " + ex.Message, showInGame: false);
            }

            try
            {
                foreach (var mapEvent in Campaign.Current.MapEventManager.MapEvents)
                {
                    if (!IsLiveRaid(mapEvent))
                    {
                        continue;
                    }

                    var village = mapEvent.MapEventSettlement;
                    if (village == null || !village.IsVillage || !IsOwnedByPlayerFaction(village) || IsCoolingDown(village, now))
                    {
                        continue;
                    }

                    _lastThreats.Add("raid:" + SafeName(village));
                    if (raid == null)
                    {
                        raid = new ThreatInfo { Settlement = village, Type = "raid" };
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG WAR] raid scan failed: " + ex.Message, showInGame: false);
            }

            // Sieges first: a fief is about to be lost; raids are interrupted next.
            if (siege != null)
            {
                return siege;
            }

            return raid;
        }

        private static MapEvent FindRaidEvent(Settlement village)
        {
            try
            {
                foreach (var mapEvent in Campaign.Current.MapEventManager.MapEvents)
                {
                    if (IsLiveRaid(mapEvent)
                        && ReferenceEquals(mapEvent.MapEventSettlement, village))
                    {
                        return mapEvent;
                    }
                }
            }
            catch
            {
            }

            return null;
        }

        private static Settlement FindOwnBesiegedSettlement()
        {
            try
            {
                foreach (var settlement in Settlement.All)
                {
                    if (settlement != null
                        && settlement.IsFortification
                        && IsOwnedByPlayerFaction(settlement)
                        && TownTargetGuard.IsBesieged(settlement))
                    {
                        return settlement;
                    }
                }
            }
            catch
            {
            }

            return null;
        }

        private static bool IsOwnedByPlayerFaction(Settlement settlement)
        {
            try
            {
                var playerClan = Hero.MainHero?.Clan;
                if (playerClan == null || settlement.OwnerClan == null)
                {
                    return false;
                }

                if (ReferenceEquals(settlement.OwnerClan, playerClan))
                {
                    return true;
                }

                var kingdom = playerClan.Kingdom;
                return kingdom != null && ReferenceEquals(settlement.OwnerClan.Kingdom, kingdom);
            }
            catch
            {
                return false;
            }
        }

        private static bool OperatorGateOpen(out long idleMs)
        {
            idleMs = -1;
            try
            {
                if (!IsGameForeground())
                {
                    // Other-app activity never blocks game life cycles.
                    return true;
                }

                var info = new LastInputInfo { cbSize = (uint)Marshal.SizeOf(typeof(LastInputInfo)) };
                if (!GetLastInputInfo(ref info))
                {
                    return false;
                }

                idleMs = (long)((uint)(GetTickCount() - info.dwTime));
                return idleMs >= IdleThresholdMs;
            }
            catch
            {
                return false;
            }
        }

        private static bool IsGameForeground()
        {
            try
            {
                var foreground = GetForegroundWindow();
                if (foreground == IntPtr.Zero)
                {
                    return false;
                }

                GetWindowThreadProcessId(foreground, out var pid);
                return pid == (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
            }
            catch
            {
                return false;
            }
        }

        private static string TargetName()
        {
            return _target == null ? null : SafeName(_target);
        }

        private static string SafeName(Settlement settlement)
        {
            var name = settlement?.Name?.ToString();
            return string.IsNullOrWhiteSpace(name) ? settlement?.StringId ?? "(unknown)" : name;
        }

        private static void WriteReport()
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.war-response/v1\",");
                builder.AppendLine("  \"enabled\": " + (DevToolsConfig.WarResponseEnabled ? "true" : "false") + ",");
                builder.AppendLine("  \"phase\": \"" + Escape(_phase) + "\",");
                builder.AppendLine("  \"autoTravelConsent\": " + AutoTravelConsentService.BuildReportJson() + ",");
                builder.AppendLine("  \"targetType\": " + FormatNullable(_targetType) + ",");
                builder.AppendLine("  \"targetId\": " + FormatNullable(_target?.StringId) + ",");
                builder.AppendLine("  \"targetName\": " + FormatNullable(TargetName()) + ",");
                builder.AppendLine("  \"detail\": \"" + Escape(_detail) + "\",");
                builder.AppendLine("  \"generatedUtc\": \"" + DateTime.UtcNow.ToString("o") + "\",");
                builder.AppendLine("  \"threats\": [" + FormatList(_lastThreats) + "],");
                builder.AppendLine("  \"events\": [" + FormatList(_events) + "]");
                builder.AppendLine("}");
                File.WriteAllText(
                    Path.Combine(BasePath.Name, ResultFileName),
                    builder.ToString(),
                    new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG WAR] write report failed: " + ex.Message, showInGame: false);
            }
        }

        private static string FormatList(List<string> items)
        {
            if (items == null || items.Count == 0)
            {
                return string.Empty;
            }

            var builder = new StringBuilder();
            for (var i = 0; i < items.Count; i++)
            {
                if (i > 0)
                {
                    builder.Append(", ");
                }

                builder.Append("\"" + Escape(items[i]) + "\"");
            }

            return builder.ToString();
        }

        private static string FormatNullable(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n")
                .Replace("\t", "\\t");
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct LastInputInfo
        {
            public uint cbSize;
            public uint dwTime;
        }

        [DllImport("user32.dll")]
        private static extern bool GetLastInputInfo(ref LastInputInfo plii);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        [DllImport("kernel32.dll")]
        private static extern uint GetTickCount();
    }
}
