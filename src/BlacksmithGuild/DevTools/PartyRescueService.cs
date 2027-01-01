using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.MapEvents;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Detects player-owned parties and trade caravans under attack, then moves the
    /// main party straight to the fight (teleport when far, AutoTravelService route
    /// for the final approach and tracking). Toggle: tbg.party_rescue on|off|toggle|status.
    /// Report: BlacksmithGuild_PartyRescue.json.
    /// </summary>
    public static class PartyRescueService
    {
        public const string NativeConsoleToggleCommand = "tbg.party_rescue";
        public const string ResultFileName = "BlacksmithGuild_PartyRescue.json";

        private const int IdleThresholdMs = 3000;
        private const int TickIntervalMs = 1000;
        private const int AttemptIntervalMs = 1200;
        private const int TravelTimeoutMs = 60000;
        private const int RetryCooldownMs = 60000;

        private static DateTime _lastTickUtc = DateTime.MinValue;
        private static MobileParty _targetParty;
        private static string _targetType;
        private static string _phase = "idle";
        private static bool _teleportIssued;
        private static DateTime _travelStartedUtc = DateTime.MinValue;
        private static DateTime _lastAttemptUtc = DateTime.MinValue;
        private static string _cooldownPartyId;
        private static DateTime _cooldownUntilUtc = DateTime.MinValue;
        private static string _detail = "idle";
        private static readonly List<string> _events = new List<string>();
        private static readonly List<string> _lastThreats = new List<string>();

        public static bool Enabled => DevToolsConfig.PartyRescueEnabled;
        public static bool HasActiveRescue => _targetParty != null && string.Equals(_phase, "traveling", StringComparison.OrdinalIgnoreCase);
        public static string Phase => _phase;

        [CommandLineFunctionality.CommandLineArgumentFunction("party_rescue", "tbg")]
        public static string PartyRescueNativeConsoleCommand(List<string> arguments)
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
                DevToolsConfig.PartyRescueEnabled = true;
                _detail = "on";
                RecordEvent("on");
                return "tbg.party_rescue: on (attacked player parties and caravans are rescued)";
            }

            if (action == "off" || action == "stop" || action == "0")
            {
                DevToolsConfig.PartyRescueEnabled = false;
                ResetTarget("off");
                RecordEvent("off");
                return "tbg.party_rescue: off";
            }

            if (action == "toggle")
            {
                DevToolsConfig.PartyRescueEnabled = !DevToolsConfig.PartyRescueEnabled;
                if (!DevToolsConfig.PartyRescueEnabled)
                {
                    ResetTarget("toggle_off");
                }

                RecordEvent("toggle");
                return "tbg.party_rescue: " + (DevToolsConfig.PartyRescueEnabled ? "on" : "off");
            }

            return "tbg.party_rescue: " + (DevToolsConfig.PartyRescueEnabled ? "on" : "off")
                + ", phase " + _phase
                + (_targetParty == null ? string.Empty : ", target " + SafeName(_targetParty))
                + " (" + _detail + ")";
        }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, NativeConsoleToggleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = $"TBG backend command '{name}' is not recognized.";
                return false;
            }

            detail = PartyRescueNativeConsoleCommand(arguments);
            return true;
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
                if (!DevToolsConfig.PartyRescueEnabled)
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

                if (BlacksmithGuild.Smithing.BlacksmithingStaminaLoopService.IsRunning
                    || BlacksmithGuild.Smithing.BlacksmithingAutopilotService.IsArmed)
                {
                    return;
                }

                if (MapTransitionGuard.ShouldDeferHeavyCampaignTouch())
                {
                    return;
                }

                if (!OperatorGateOpen(out _))
                {
                    return;
                }

                Tick(now);
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG RESCUE] tick failed: " + ex.Message, showInGame: false);
            }
        }

        private static void Tick(DateTime now)
        {
            var main = MobileParty.MainParty;
            if (_targetParty == null)
            {
                var threat = FindThreat(now);
                if (threat == null)
                {
                    _phase = "idle";
                    _detail = "no player party or caravan under attack";
                    return;
                }

                _targetParty = threat.Value.Party;
                _targetType = threat.Value.Type;
                _phase = "traveling";
                _teleportIssued = false;
                _travelStartedUtc = now;
                _lastAttemptUtc = DateTime.MinValue;
                _detail = "responding to attacked " + _targetType + " " + SafeName(_targetParty);
                RecordEvent("detected:" + _targetType + ":" + SafeName(_targetParty));
                DebugLogger.Test("[TBG RESCUE] " + _detail, showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("Party Rescue", _detail + "."));
                return;
            }

            if (!StillUnderAttack(_targetParty))
            {
                RecordEvent("attack_ended:" + _targetType + ":" + SafeName(_targetParty));
                ResetTarget("attack ended or party lost");
                return;
            }

            if (main.MapEvent != null && _targetParty.MapEvent != null
                && ReferenceEquals(main.MapEvent, _targetParty.MapEvent))
            {
                RecordEvent("joined_battle:" + SafeName(_targetParty));
                ResetTarget("joined battle for " + SafeName(_targetParty));
                return;
            }

            if ((now - _travelStartedUtc).TotalMilliseconds > TravelTimeoutMs)
            {
                var name = SafeName(_targetParty);
                var id = SafeId(_targetParty);
                RecordEvent("travel_timeout:" + name);
                SuppressParty(id, now);
                ResetTarget("travel to " + name + " timed out");
                return;
            }

            if ((now - _lastAttemptUtc).TotalMilliseconds < AttemptIntervalMs)
            {
                return;
            }

            _lastAttemptUtc = now;
            var distance = main.GetPosition2D.Distance(_targetParty.GetPosition2D);
            if (!_teleportIssued && distance > 3f)
            {
                try
                {
                    if (TeleportService.TryTeleportToParty(_targetParty, "party_rescue", out var teleportDetail))
                    {
                        _teleportIssued = true;
                        _detail = "teleported to attacked " + _targetType + " " + SafeName(_targetParty);
                        RecordEvent("teleported:" + SafeName(_targetParty) + " " + teleportDetail);
                        DebugLogger.Test("[TBG RESCUE] " + _detail, showInGame: false);
                    }
                }
                catch (Exception ex)
                {
                    DebugLogger.Test("[TBG RESCUE] teleport failed: " + ex.Message, showInGame: false);
                }
            }

            if (!AutoTravelService.HasActiveRoute
                || !ReferenceEquals(AutoTravelService.ActiveRouteParty, _targetParty))
            {
                if (AutoTravelService.TryStartTravelToParty(_targetParty, "party_rescue", out var travelDetail))
                {
                    _detail = "auto-traveling to attacked " + _targetType + " " + SafeName(_targetParty);
                    try
                    {
                        CampaignClockResumeHelper.EnsureClockRunning("party_rescue");
                    }
                    catch
                    {
                    }

                    DebugLogger.Test("[TBG RESCUE] " + _detail + " (" + travelDetail + ")", showInGame: false);
                }
                else
                {
                    _detail = "travel attempt: " + (travelDetail ?? AutoTravelService.LastFailReason ?? "unknown");
                }
            }
        }

        private static void ResetTarget(string detail)
        {
            var target = _targetParty;
            _targetParty = null;
            _targetType = null;
            _phase = "idle";
            _teleportIssued = false;
            _detail = detail ?? "idle";
            if (target != null)
            {
                AutoTravelService.CancelPartyRoute(target);
            }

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

        private static bool StillUnderAttack(MobileParty party)
        {
            if (party == null || !party.IsActive || ReferenceEquals(party, MobileParty.MainParty))
            {
                return false;
            }

            if (party.LeaderHero != null && !party.LeaderHero.IsAlive)
            {
                return false;
            }

            return IsUnderAttack(party, out _);
        }

        private struct ThreatInfo
        {
            public MobileParty Party;
            public string Type;
            public int Priority;
            public float Distance;
        }

        private static ThreatInfo? FindThreat(DateTime now)
        {
            _lastThreats.Clear();
            ThreatInfo? best = null;
            try
            {
                var main = MobileParty.MainParty;
                var mainHero = Hero.MainHero;
                var playerClan = Clan.PlayerClan ?? mainHero?.Clan;
                if (playerClan == null)
                {
                    return null;
                }

                foreach (var party in MobileParty.All.ToList())
                {
                    if (party == null || ReferenceEquals(party, main) || !IsPlayerOwnedParty(party, mainHero, playerClan))
                    {
                        continue;
                    }

                    if (IsCoolingDown(party, now))
                    {
                        continue;
                    }

                    if (!IsUnderAttack(party, out var attacker))
                    {
                        continue;
                    }

                    var type = DescribePartyType(party);
                    _lastThreats.Add(type + ":" + SafeName(party) + " by " + (attacker ?? "hostile"));
                    var priority = PartyPriority(party, mainHero, playerClan);
                    var distance = main == null ? 0f : main.GetPosition2D.Distance(party.GetPosition2D);
                    var candidate = new ThreatInfo
                    {
                        Party = party,
                        Type = type,
                        Priority = priority,
                        Distance = distance
                    };
                    if (best == null
                        || candidate.Priority < best.Value.Priority
                        || (candidate.Priority == best.Value.Priority && candidate.Distance < best.Value.Distance))
                    {
                        best = candidate;
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG RESCUE] threat scan failed: " + ex.Message, showInGame: false);
            }

            return best;
        }

        private static bool IsPlayerOwnedParty(MobileParty party, Hero mainHero, Clan playerClan)
        {
            try
            {
                if (party.ActualClan != null && ReferenceEquals(party.ActualClan, playerClan))
                {
                    return true;
                }

                if (party.Owner != null
                    && (ReferenceEquals(party.Owner, mainHero) || ReferenceEquals(party.Owner.Clan, playerClan)))
                {
                    return true;
                }

                if (party.LeaderHero != null && ReferenceEquals(party.LeaderHero.Clan, playerClan))
                {
                    return true;
                }
            }
            catch
            {
            }

            return false;
        }

        private static int PartyPriority(MobileParty party, Hero mainHero, Clan playerClan)
        {
            try
            {
                var leader = party.LeaderHero;
                if (leader != null && mainHero != null && (ReferenceEquals(leader, mainHero.Spouse)
                    || (mainHero.Children != null && mainHero.Children.Contains(leader))
                    || leader.IsPlayerCompanion))
                {
                    return 0;
                }

                if (party.IsCaravan)
                {
                    return 1;
                }

                if (playerClan?.Companions != null && leader != null && playerClan.Companions.Contains(leader))
                {
                    return 1;
                }
            }
            catch
            {
            }

            return 2;
        }

        private static bool IsUnderAttack(MobileParty party, out string attacker)
        {
            attacker = null;
            try
            {
                var mapEvent = party.MapEvent ?? party.Party?.MapEvent;
                if (mapEvent != null && !mapEvent.IsFinalized && mapEvent.State != MapEventState.WaitingRemoval)
                {
                    var side = party.MapEventSide ?? party.Party?.MapEventSide;
                    var other = side?.OtherSide;
                    if (other != null)
                    {
                        var enemyFaction = other.MapFaction;
                        var ownFaction = party.MapFaction;
                        if (enemyFaction != null
                            && (ownFaction == null || !ReferenceEquals(enemyFaction, ownFaction)))
                        {
                            attacker = SafeName(other.LeaderParty?.MobileParty) ?? enemyFaction.Name?.ToString() ?? "hostile";
                            return true;
                        }
                    }
                }

            }
            catch
            {
            }

            return false;
        }

        private static string DescribePartyType(MobileParty party)
        {
            try
            {
                if (party.IsCaravan)
                {
                    return "caravan";
                }

                var leader = party.LeaderHero;
                var mainHero = Hero.MainHero;
                if (leader != null && mainHero != null && (ReferenceEquals(leader, mainHero.Spouse)
                    || (mainHero.Children != null && mainHero.Children.Contains(leader))))
                {
                    return "family";
                }

                if (leader != null && leader.IsPlayerCompanion)
                {
                    return "companion";
                }
            }
            catch
            {
            }

            return "party";
        }

        private static bool IsCoolingDown(MobileParty party, DateTime now)
        {
            return party != null
                && !string.IsNullOrEmpty(_cooldownPartyId)
                && string.Equals(SafeId(party), _cooldownPartyId, StringComparison.Ordinal)
                && now < _cooldownUntilUtc;
        }

        private static void SuppressParty(string partyId, DateTime now)
        {
            if (string.IsNullOrEmpty(partyId))
            {
                return;
            }

            _cooldownPartyId = partyId;
            _cooldownUntilUtc = now.AddMilliseconds(RetryCooldownMs);
        }

        private static bool OperatorGateOpen(out long idleMs)
        {
            idleMs = -1;
            try
            {
                if (!IsGameForeground())
                {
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

        private static string SafeName(MobileParty party)
        {
            try
            {
                var name = party?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? SafeId(party) : name;
            }
            catch
            {
                return "(unknown)";
            }
        }

        private static string SafeId(MobileParty party)
        {
            try
            {
                return party?.StringId ?? "(unknown)";
            }
            catch
            {
                return "(unknown)";
            }
        }

        private static void WriteReport()
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.party-rescue/v1\",");
                builder.AppendLine("  \"enabled\": " + (DevToolsConfig.PartyRescueEnabled ? "true" : "false") + ",");
                builder.AppendLine("  \"phase\": \"" + Escape(_phase) + "\",");
                builder.AppendLine("  \"targetType\": " + FormatNullable(_targetType) + ",");
                builder.AppendLine("  \"targetId\": " + FormatNullable(_targetParty == null ? null : SafeId(_targetParty)) + ",");
                builder.AppendLine("  \"targetName\": " + FormatNullable(_targetParty == null ? null : SafeName(_targetParty)) + ",");
                builder.AppendLine("  \"detail\": \"" + Escape(_detail) + "\",");
                builder.AppendLine("  \"generatedUtc\": \"" + DateTime.UtcNow.ToString("o") + "\",");
                builder.AppendLine("  \"threats\": " + FormatList(_lastThreats) + ",");
                builder.AppendLine("  \"events\": " + FormatList(_events));
                builder.AppendLine("}");
                File.WriteAllText(
                    Path.Combine(BasePath.Name, ResultFileName),
                    builder.ToString(),
                    new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG RESCUE] write report failed: " + ex.Message, showInGame: false);
            }
        }

        private static string FormatList(List<string> items)
        {
            if (items == null || items.Count == 0)
            {
                return "[]";
            }

            return "[" + string.Join(", ", items.Select(item => "\"" + Escape(item) + "\"")) + "]";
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
