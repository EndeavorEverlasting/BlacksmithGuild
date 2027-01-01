using System;
using System.Collections.Generic;
using System.Globalization;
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
    /// Detects player-owned parties and trade caravans under attack, then sends an idle
    /// player-clan party (companion, family or clan party, including an army led by one)
    /// straight to the fight. The main party is not teleported or pulled off its workflow.
    /// Severity and helper win chance are reported as 90% confidence intervals.
    /// Toggle: tbg.party_rescue on|off|toggle|status.
    /// Report: BlacksmithGuild_PartyRescue.json.
    /// </summary>
    public static class PartyRescueService
    {
        public const string NativeConsoleToggleCommand = "tbg.party_rescue";
        public const string ResultFileName = "BlacksmithGuild_PartyRescue.json";

        private const int IdleThresholdMs = 3000;
        private const int TickIntervalMs = 1000;
        private const int AttemptIntervalMs = 1000;
        private const int TravelTimeoutMs = 90000;
        private const int RetryCooldownMs = 60000;

        private static DateTime _lastTickUtc = DateTime.MinValue;
        private static MobileParty _targetParty;
        private static MobileParty _helperParty;
        private static MobileParty _attackerParty;
        private static string _targetType;
        private static string _phase = "idle";
        private static bool _helperTeleported;
        private static bool _helperJoined;
        private static DateTime _travelStartedUtc = DateTime.MinValue;
        private static DateTime _lastAttemptUtc = DateTime.MinValue;
        private static string _cooldownPartyId;
        private static DateTime _cooldownUntilUtc = DateTime.MinValue;
        private static string _detail = "idle";
        private static string _attackerName;
        private static RescueAssessment _assessment;
        private static readonly List<string> _events = new List<string>();
        private static readonly List<string> _lastThreats = new List<string>();

        private sealed class RescueAssessment
        {
            public string HelperId;
            public string HelperName;
            public string HelperKind;
            public float HelperStrength;
            public float TargetStrength;
            public float AttackerStrength;
            public float Severity;
            public float SeverityLow;
            public float SeverityHigh;
            public float WinChance;
            public float WinLow;
            public float WinHigh;
            public float HelperDistance;
            public string AttackerName;
            public float TargetDistanceToMain;
        }

        public static bool Enabled => DevToolsConfig.PartyRescueEnabled;
        public static bool HasActiveRescue => _targetParty != null && !string.Equals(_phase, "idle", StringComparison.OrdinalIgnoreCase);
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
                return "tbg.party_rescue: on (attacked player parties and caravans are rescued by idle clan parties; the main party is not teleported)";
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
                + (_helperParty == null ? string.Empty : ", helper " + SafeName(_helperParty))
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
            var mainHero = Hero.MainHero;
            var playerClan = Clan.PlayerClan ?? mainHero?.Clan;
            if (_targetParty == null)
            {
                var threat = FindThreat(now, playerClan, mainHero);
                if (threat == null)
                {
                    _phase = "idle";
                    _detail = "no player party or caravan under attack";
                    return;
                }

                _targetParty = threat.Value.Party;
                _targetType = threat.Value.Type;
                _attackerParty = threat.Value.AttackerParty;
                _attackerName = threat.Value.AttackerName;
                _phase = "dispatching";
                _helperParty = null;
                _helperTeleported = false;
                _helperJoined = false;
                _travelStartedUtc = now;
                _lastAttemptUtc = DateTime.MinValue;
                _assessment = Assess(_targetParty, _targetType, _attackerParty, _attackerName, playerClan, mainHero, main);
                RecordEvent("detected:" + _targetType + ":" + SafeName(_targetParty)
                    + " attacker=" + _attackerName
                    + " severity=" + Percent(_assessment.Severity)
                    + "% ci90=" + Percent(_assessment.SeverityLow) + "-" + Percent(_assessment.SeverityHigh));
                DebugLogger.Test("[TBG RESCUE] detected " + _detail, showInGame: false);

                if (_assessment.HelperId == null)
                {
                    _detail = "no idle clan party available for " + SafeName(_targetParty);
                    SuppressParty(SafeId(_targetParty), now);
                    GranularActivityService.RescueStep("no_helper", _detail, BuildAssessmentFields(), "warn");
                    GranularActivityService.Notify(
                        "Party Rescue",
                        "no_helper",
                        $"Attacked {_targetType} {SafeName(_targetParty)} by {_attackerName}. Severity {Percent(_assessment.Severity)}% (90% CI {Percent(_assessment.SeverityLow)}-{Percent(_assessment.SeverityHigh)}%). No idle clan party or army is available; main party was not moved.",
                        "battle",
                        "warn",
                        _targetParty.Position);
                    ResetTarget(_detail);
                    return;
                }

                _helperParty = FindHelperPartyById(_assessment.HelperId);
                _detail = "dispatching " + _assessment.HelperKind + " " + _assessment.HelperName
                    + " to attacked " + _targetType + " " + SafeName(_targetParty);
                GranularActivityService.RescueStep("detected", BuildDispatchMessage(), BuildAssessmentFields(), "warn");
                GranularActivityService.Notify(
                    "Party Rescue",
                    "alert",
                    BuildDispatchMessage(),
                    "battle",
                    "warn",
                    _targetParty.Position);
            }

            if (!StillUnderAttack(_targetParty, out var liveAttacker, out var liveTargetSide, out var liveEnemySide))
            {
                RecordEvent("attack_ended:" + _targetType + ":" + SafeName(_targetParty));
                GranularActivityService.RescueStep(
                    "resolved",
                    "attack ended for " + SafeName(_targetParty)
                        + (_helperJoined ? " after helper " + SafeName(_helperParty) + " joined" : string.Empty),
                    BuildAssessmentFields(),
                    "success");
                GranularActivityService.Notify(
                    "Party Rescue",
                    "resolved",
                    "Attack ended for " + _targetType + " " + SafeName(_targetParty)
                        + (_helperJoined ? ". Helper " + SafeName(_helperParty) + " reached the fight." : "."),
                    "battle",
                    "success");
                ResetTarget("attack ended for " + SafeName(_targetParty));
                return;
            }

            if (_helperParty == null || !_helperParty.IsActive
                || (_helperParty.LeaderHero != null && !_helperParty.LeaderHero.IsAlive))
            {
                _detail = "dispatched helper is no longer available for " + SafeName(_targetParty);
                SuppressParty(SafeId(_targetParty), now);
                GranularActivityService.RescueStep("helper_lost", _detail, BuildAssessmentFields(), "warn");
                GranularActivityService.Notify("Party Rescue", "helper_lost", _detail + ". Main party was not moved.", "battle", "warn");
                ResetTarget(_detail);
                return;
            }

            if (_helperJoined || HelperIsInBattle(_helperParty, _targetParty))
            {
                if (!_helperJoined)
                {
                    _helperJoined = true;
                    _phase = "dispatched";
                    RecordEvent("helper_in_battle:" + SafeName(_helperParty) + " for " + SafeName(_targetParty));
                    GranularActivityService.RescueStep("helper_in_battle", BuildJoinedMessage(), BuildAssessmentFields(), "success");
                    GranularActivityService.Notify(
                        "Party Rescue",
                        "dispatched",
                        BuildJoinedMessage(),
                        "battle",
                        "success",
                        _targetParty.Position);
                }

                return;
            }

            if ((now - _travelStartedUtc).TotalMilliseconds > TravelTimeoutMs)
            {
                var name = SafeName(_targetParty);
                RecordEvent("dispatch_timeout:" + name);
                SuppressParty(SafeId(_targetParty), now);
                GranularActivityService.RescueStep("timeout", "dispatch to " + name + " timed out", BuildAssessmentFields(), "warn");
                GranularActivityService.Notify("Party Rescue", "timeout", "Helper dispatch to " + name + " timed out. Main party was not moved.", "battle", "warn");
                ResetTarget("dispatch to " + name + " timed out");
                return;
            }

            if ((now - _lastAttemptUtc).TotalMilliseconds < AttemptIntervalMs)
            {
                return;
            }

            _lastAttemptUtc = now;
            var distance = _helperParty.GetPosition2D.Distance(_targetParty.GetPosition2D);
            if (!_helperTeleported && distance > 3f)
            {
                if (TryTeleportHelper(_helperParty, _targetParty, out var teleportDetail))
                {
                    _helperTeleported = true;
                    _detail = "teleported helper " + SafeName(_helperParty) + " to " + SafeName(_targetParty);
                    RecordEvent("helper_teleported:" + SafeName(_helperParty) + " " + teleportDetail);
                    GranularActivityService.RescueStep("helper_teleported", _detail + " (" + teleportDetail + ")", BuildAssessmentFields(), "warn");
                    DebugLogger.Test("[TBG RESCUE] " + _detail, showInGame: false);
                }
                else
                {
                    // Keep the helper walking if direct positioning is unavailable.
                    try
                    {
                        _helperParty.SetMoveGoToPoint(_targetParty.Position, MobileParty.NavigationType.Default);
                        CampaignClockResumeHelper.EnsureClockRunning("party_rescue_helper");
                    }
                    catch (Exception ex)
                    {
                        GranularActivityService.RescueStep("helper_move_failed", ex.Message, BuildAssessmentFields(), "warn");
                    }
                }
            }

            if (_helperTeleported || distance <= 3.5f)
            {
                if (TryJoinHelperSide(_helperParty, _targetParty, out var joinDetail))
                {
                    _helperJoined = true;
                    _phase = "dispatched";
                    _detail = "joined helper " + SafeName(_helperParty) + " to battle for " + SafeName(_targetParty);
                    RecordEvent("helper_joined_map_event:" + SafeName(_targetParty) + " " + joinDetail);
                    DebugLogger.Test("[TBG RESCUE] " + _detail, showInGame: false);
                    GranularActivityService.RescueStep("helper_joined", BuildJoinedMessage() + " (" + joinDetail + ")", BuildAssessmentFields(), "success");
                    GranularActivityService.Notify(
                        "Party Rescue",
                        "dispatched",
                        BuildJoinedMessage(),
                        "battle",
                        "success",
                        _targetParty.Position);
                }
            }
        }

        private static RescueAssessment Assess(
            MobileParty target,
            string targetType,
            MobileParty attackerParty,
            string attackerName,
            Clan playerClan,
            Hero mainHero,
            MobileParty main)
        {
            var result = new RescueAssessment
            {
                AttackerName = attackerName ?? "hostile"
            };
            try
            {
                var targetSide = target.MapEventSide ?? target.Party?.MapEventSide;
                var enemySide = targetSide?.OtherSide;
                result.TargetStrength = SideStrength(targetSide);
                result.AttackerStrength = SideStrength(enemySide);
                result.TargetDistanceToMain = main == null ? 0f : main.GetPosition2D.Distance(target.GetPosition2D);
                if (result.TargetStrength <= 0f)
                {
                    result.TargetStrength = PartyStrength(target);
                }

                if (result.AttackerStrength <= 0f)
                {
                    result.AttackerStrength = PartyStrength(attackerParty);
                }

                if (result.AttackerStrength <= 0f)
                {
                    result.AttackerStrength = 1f;
                }

                var helper = FindBestHelper(target, attackerParty, main, mainHero, playerClan);
                if (helper != null)
                {
                    result.HelperId = SafeId(helper);
                    result.HelperName = SafeName(helper);
                    result.HelperKind = DescribeHelperKind(helper);
                    result.HelperStrength = HelperStrength(helper);
                    result.HelperDistance = main == null ? 0f : main.GetPosition2D.Distance(helper.GetPosition2D);
                    if (result.HelperStrength <= 0f)
                    {
                        result.HelperStrength = PartyStrength(helper);
                    }
                }

                var lossChance = result.AttackerStrength / (result.AttackerStrength + result.TargetStrength);
                var typeBonus = string.Equals(targetType, "family", StringComparison.OrdinalIgnoreCase)
                    ? 0.15f
                    : (string.Equals(targetType, "caravan", StringComparison.OrdinalIgnoreCase) ? 0.05f : 0.10f);
                var severity = Clamp01(0.25f + 0.60f * lossChance + typeBonus);
                var targetCount = Math.Max(1f, result.TargetStrength / 4f + result.AttackerStrength / 4f);
                var severitySe = 0.07f + 0.12f / (float)Math.Sqrt(Math.Min(400f, Math.Max(8f, targetCount)));
                result.Severity = severity;
                result.SeverityLow = Clamp01(severity - 1.645f * severitySe);
                result.SeverityHigh = Clamp01(severity + 1.645f * severitySe);

                if (result.HelperStrength > 0f)
                {
                    var combined = result.HelperStrength + result.TargetStrength;
                    var ratio = combined / Math.Max(1f, result.AttackerStrength);
                    var win = 1f / (1f + (float)Math.Exp(-2.2f * (ratio - 1f)));
                    var nEff = Math.Min(400f, Math.Max(8f, combined / 5f + result.AttackerStrength / 5f));
                    var pSe = (float)Math.Sqrt(Math.Max(0.01f, win * (1f - win)) / nEff) + 0.05f;
                    result.WinChance = Clamp01(win);
                    result.WinLow = Clamp01(win - 1.645f * pSe);
                    result.WinHigh = Clamp01(win + 1.645f * pSe);
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG RESCUE] assessment failed: " + ex.Message, showInGame: false);
            }

            return result;
        }

        private static MobileParty FindBestHelper(
            MobileParty target,
            MobileParty attacker,
            MobileParty main,
            Hero mainHero,
            Clan playerClan)
        {
            MobileParty best = null;
            var bestPriority = int.MaxValue;
            var bestStrength = -1f;
            try
            {
                foreach (var party in MobileParty.All.ToList())
                {
                    if (party == null || !party.IsActive || party.Party == null
                        || ReferenceEquals(party, main) || ReferenceEquals(party, target) || ReferenceEquals(party, attacker))
                    {
                        continue;
                    }

                    if (!IsPlayerOwnedParty(party, mainHero, playerClan))
                    {
                        continue;
                    }

                    if (party.IsCaravan || party.IsVillager || party.IsMilitia || party.IsBandit)
                    {
                        continue;
                    }

                    if (party.MapEvent != null || party.CurrentSettlement != null)
                    {
                        continue;
                    }

                    if (party.LeaderHero != null && !party.LeaderHero.IsAlive)
                    {
                        continue;
                    }

                    if (party.Army != null && !ReferenceEquals(party.Army.LeaderParty, party))
                    {
                        // Followers move with their army leader; only the leader party is a dispatch target.
                        continue;
                    }

                    var strength = HelperStrength(party);
                    if (strength <= 0f && (party.Party?.NumberOfAllMembers ?? 0) <= 0)
                    {
                        continue;
                    }

                    var priority = HelperPriority(party, mainHero, playerClan);
                    if (best == null || priority < bestPriority || (priority == bestPriority && strength > bestStrength))
                    {
                        best = party;
                        bestPriority = priority;
                        bestStrength = strength;
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG RESCUE] helper scan failed: " + ex.Message, showInGame: false);
            }

            return best;
        }

        private static MobileParty FindHelperPartyById(string id)
        {
            if (string.IsNullOrEmpty(id))
            {
                return null;
            }

            try
            {
                return MobileParty.All.FirstOrDefault(p => p != null && string.Equals(SafeId(p), id, StringComparison.Ordinal));
            }
            catch
            {
                return null;
            }
        }

        private static int HelperPriority(MobileParty party, Hero mainHero, Clan playerClan)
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

                if (leader != null && playerClan?.Companions != null && playerClan.Companions.Contains(leader))
                {
                    return 1;
                }
            }
            catch
            {
            }

            return 2;
        }

        private static string DescribeHelperKind(MobileParty party)
        {
            try
            {
                if (party.Army != null && ReferenceEquals(party.Army.LeaderParty, party))
                {
                    return "army";
                }

                var leader = party.LeaderHero;
                var mainHero = Hero.MainHero;
                if (leader != null && mainHero != null && (ReferenceEquals(leader, mainHero.Spouse)
                    || (mainHero.Children != null && mainHero.Children.Contains(leader))))
                {
                    return "family party";
                }

                if (leader != null && (leader.IsPlayerCompanion
                    || (Clan.PlayerClan?.Companions != null && Clan.PlayerClan.Companions.Contains(leader))))
                {
                    return "companion party";
                }
            }
            catch
            {
            }

            return "clan party";
        }

        private static float HelperStrength(MobileParty helper)
        {
            try
            {
                if (helper?.Army != null && ReferenceEquals(helper.Army.LeaderParty, helper))
                {
                    return helper.Army.EstimatedStrength > 0f
                        ? helper.Army.EstimatedStrength
                        : helper.Army.TotalHealthyMembers;
                }
            }
            catch
            {
            }

            return PartyStrength(helper);
        }

        private static float PartyStrength(MobileParty party)
        {
            if (party == null)
            {
                return 0f;
            }

            try
            {
                var strength = party.Party?.EstimatedStrength ?? 0f;
                if (strength > 0f)
                {
                    return strength;
                }
            }
            catch
            {
            }

            try
            {
                return party.Party?.NumberOfHealthyMembers ?? 0;
            }
            catch
            {
                return 0f;
            }
        }

        private static float SideStrength(MapEventSide side)
        {
            if (side == null)
            {
                return 0f;
            }

            var total = 0f;
            try
            {
                foreach (var mapEventParty in side.Parties)
                {
                    try
                    {
                        var partyBase = mapEventParty?.Party;
                        var strength = partyBase?.EstimatedStrength ?? 0f;
                        total += strength;
                        if (strength <= 0f)
                        {
                            total += partyBase?.NumberOfHealthyMembers ?? 0;
                        }
                    }
                    catch
                    {
                    }
                }
            }
            catch
            {
            }

            if (total <= 0f)
            {
                try
                {
                    total = side.LeaderParty?.EstimatedStrength ?? 0f;
                }
                catch
                {
                }
            }

            return total;
        }

        private static bool TryTeleportHelper(MobileParty helper, MobileParty target, out string detail)
        {
            detail = null;
            try
            {
                if (helper == null || target == null || helper.Party == null || target.Party == null)
                {
                    detail = "helper or target unavailable";
                    return false;
                }

                var before = helper.GetPosition2D.Distance(target.GetPosition2D);
                var destination = target.Position;
                helper.Position = destination;
                try
                {
                    helper.SetMoveModeHold();
                }
                catch
                {
                }

                var movedParties = 1;
                if (helper.Army != null && ReferenceEquals(helper.Army.LeaderParty, helper))
                {
                    try
                    {
                        foreach (var member in helper.Army.Parties)
                        {
                            if (member == null || ReferenceEquals(member, helper) || member.Party == null)
                            {
                                continue;
                            }

                            member.Position = destination;
                            try
                            {
                                member.SetMoveModeHold();
                            }
                            catch
                            {
                            }

                            movedParties++;
                        }
                    }
                    catch
                    {
                    }
                }

                try
                {
                    CampaignClockResumeHelper.EnsureClockRunning("party_rescue_helper_teleport");
                }
                catch
                {
                }

                var after = helper.GetPosition2D.Distance(target.GetPosition2D);
                detail = "moved " + movedParties + " party/parties from "
                    + before.ToString("0.#", CultureInfo.InvariantCulture) + " to "
                    + after.ToString("0.#", CultureInfo.InvariantCulture) + " units";
                return true;
            }
            catch (Exception ex)
            {
                detail = "helper teleport failed: " + ex.Message;
                DebugLogger.Test("[TBG RESCUE] " + detail, showInGame: false);
                return false;
            }
        }

        private static bool TryJoinHelperSide(MobileParty helper, MobileParty target, out string detail)
        {
            detail = null;
            try
            {
                if (helper == null || target == null || helper.Party == null)
                {
                    detail = "helper or target unavailable";
                    return false;
                }

                var mapEvent = target.MapEvent ?? target.Party?.MapEvent;
                if (mapEvent == null || mapEvent.IsFinalized || mapEvent.State == MapEventState.WaitingRemoval)
                {
                    detail = "target map event is no longer live";
                    return false;
                }

                if (helper.MapEvent != null)
                {
                    var already = ReferenceEquals(helper.MapEvent, mapEvent);
                    detail = already
                        ? "helper already in target map event"
                        : "helper is already in another map event";
                    return already;
                }

                var targetSide = target.MapEventSide ?? target.Party?.MapEventSide;
                if (targetSide == null)
                {
                    detail = "target map event side is unavailable";
                    return false;
                }

                helper.Party.MapEventSide = targetSide;
                var joined = helper.MapEvent != null && ReferenceEquals(helper.MapEvent, mapEvent);
                if (joined && helper.Army != null && ReferenceEquals(helper.Army.LeaderParty, helper))
                {
                    try
                    {
                        foreach (var member in helper.Army.Parties)
                        {
                            if (member == null || ReferenceEquals(member, helper) || member.Party == null || member.MapEvent != null)
                            {
                                continue;
                            }

                            member.Party.MapEventSide = targetSide;
                        }
                    }
                    catch
                    {
                    }
                }

                detail = joined
                    ? "helper joined " + SafeName(target) + " on " + targetSide.MissionSide
                    : "helper map event side assignment did not attach";
                return joined;
            }
            catch (Exception ex)
            {
                detail = "helper join failed: " + ex.Message;
                DebugLogger.Test("[TBG RESCUE] " + detail, showInGame: false);
                return false;
            }
        }

        private static bool HelperIsInBattle(MobileParty helper, MobileParty target)
        {
            try
            {
                return helper != null && target != null && helper.MapEvent != null && target.MapEvent != null
                    && ReferenceEquals(helper.MapEvent, target.MapEvent);
            }
            catch
            {
                return false;
            }
        }

        private static void ResetTarget(string detail)
        {
            _targetParty = null;
            _helperParty = null;
            _attackerParty = null;
            _attackerName = null;
            _targetType = null;
            _assessment = null;
            _phase = "idle";
            _helperTeleported = false;
            _helperJoined = false;
            _detail = detail ?? "idle";
            WriteReport();
        }

        private static void RecordEvent(string text)
        {
            _events.Add(DateTime.UtcNow.ToString("o") + " " + text);
            if (_events.Count > 40)
            {
                _events.RemoveAt(0);
            }

            _detail = text;
            WriteReport();
        }

        private static string BuildDispatchMessage()
        {
            if (_assessment == null)
            {
                return _detail;
            }

            return "Attacked " + _targetType + " " + SafeName(_targetParty) + " by " + _attackerName
                + ". Severity " + Percent(_assessment.Severity)
                + "% (90% CI " + Percent(_assessment.SeverityLow) + "-" + Percent(_assessment.SeverityHigh)
                + "%). Sending " + _assessment.HelperKind + " " + _assessment.HelperName
                + " (strength " + _assessment.HelperStrength.ToString("0", CultureInfo.InvariantCulture)
                + "). Win chance " + Percent(_assessment.WinChance)
                + "% (90% CI " + Percent(_assessment.WinLow) + "-" + Percent(_assessment.WinHigh)
                + "%). Main party stays on its workflow.";
        }

        private static string BuildJoinedMessage()
        {
            if (_assessment == null || _helperParty == null)
            {
                return _detail;
            }

            return _assessment.HelperKind + " " + SafeName(_helperParty) + " joined the defense of "
                + _targetType + " " + SafeName(_targetParty)
                + " against " + _attackerName
                + ". Severity " + Percent(_assessment.Severity)
                + "% (90% CI " + Percent(_assessment.SeverityLow) + "-" + Percent(_assessment.SeverityHigh)
                + "%). Win chance " + Percent(_assessment.WinChance)
                + "% (90% CI " + Percent(_assessment.WinLow) + "-" + Percent(_assessment.WinHigh) + "%).";
        }

        private static Dictionary<string, string> BuildAssessmentFields()
        {
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (_assessment == null)
            {
                return fields;
            }

            fields["severity"] = Percent(_assessment.Severity) + "%";
            fields["severityCi90"] = Percent(_assessment.SeverityLow) + "-" + Percent(_assessment.SeverityHigh) + "%";
            fields["winChance"] = Percent(_assessment.WinChance) + "%";
            fields["winCi90"] = Percent(_assessment.WinLow) + "-" + Percent(_assessment.WinHigh) + "%";
            fields["helper"] = _assessment.HelperName;
            fields["helperKind"] = _assessment.HelperKind;
            fields["helperStrength"] = _assessment.HelperStrength.ToString("0", CultureInfo.InvariantCulture);
            fields["targetStrength"] = _assessment.TargetStrength.ToString("0", CultureInfo.InvariantCulture);
            fields["attackerStrength"] = _assessment.AttackerStrength.ToString("0", CultureInfo.InvariantCulture);
            fields["targetType"] = _targetType;
            fields["target"] = _targetParty == null ? null : SafeName(_targetParty);
            fields["attacker"] = _attackerName;
            return fields;
        }

        private static int Percent(float value)
        {
            return (int)Math.Round(Clamp01(value) * 100f, MidpointRounding.AwayFromZero);
        }

        private static float Clamp01(float value)
        {
            return value < 0f ? 0f : (value > 1f ? 1f : value);
        }

        private static bool StillUnderAttack(
            MobileParty party,
            out MobileParty attackerParty,
            out MapEventSide targetSide,
            out MapEventSide enemySide)
        {
            attackerParty = null;
            targetSide = null;
            enemySide = null;
            if (party == null || !party.IsActive || ReferenceEquals(party, MobileParty.MainParty))
            {
                return false;
            }

            if (party.LeaderHero != null && !party.LeaderHero.IsAlive)
            {
                return false;
            }

            return IsUnderAttack(party, out _, out targetSide, out enemySide, out attackerParty);
        }

        private struct ThreatInfo
        {
            public MobileParty Party;
            public MobileParty AttackerParty;
            public string AttackerName;
            public string Type;
            public int Priority;
            public float Distance;
        }

        private static ThreatInfo? FindThreat(DateTime now, Clan playerClan, Hero mainHero)
        {
            _lastThreats.Clear();
            ThreatInfo? best = null;
            try
            {
                var main = MobileParty.MainParty;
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

                    if (main != null && main.MapEvent != null && party.MapEvent != null
                        && ReferenceEquals(main.MapEvent, party.MapEvent))
                    {
                        continue;
                    }

                    if (!IsUnderAttack(party, out var attackerName, out _, out _, out var attackerParty))
                    {
                        continue;
                    }

                    var type = DescribePartyType(party);
                    _lastThreats.Add(type + ":" + SafeName(party) + " by " + (attackerName ?? "hostile"));
                    var priority = PartyPriority(party, mainHero, playerClan);
                    var distance = main == null ? 0f : main.GetPosition2D.Distance(party.GetPosition2D);
                    var candidate = new ThreatInfo
                    {
                        Party = party,
                        AttackerParty = attackerParty,
                        AttackerName = attackerName,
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

        private static bool IsUnderAttack(
            MobileParty party,
            out string attackerName,
            out MapEventSide targetSide,
            out MapEventSide enemySide,
            out MobileParty attackerParty)
        {
            attackerName = null;
            targetSide = null;
            enemySide = null;
            attackerParty = null;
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
                            targetSide = side;
                            enemySide = other;
                            attackerParty = other.LeaderParty?.MobileParty;
                            attackerName = SafeName(attackerParty) ?? enemyFaction.Name?.ToString() ?? "hostile";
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
                var a = _assessment;
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.party-rescue/v2\",");
                builder.AppendLine("  \"enabled\": " + (DevToolsConfig.PartyRescueEnabled ? "true" : "false") + ",");
                builder.AppendLine("  \"dispatchMode\": \"idle_clan_party\",");
                builder.AppendLine("  \"mainPartyMoved\": false,");
                builder.AppendLine("  \"phase\": \"" + Escape(_phase) + "\",");
                builder.AppendLine("  \"targetType\": " + FormatNullable(_targetType) + ",");
                builder.AppendLine("  \"targetId\": " + FormatNullable(_targetParty == null ? null : SafeId(_targetParty)) + ",");
                builder.AppendLine("  \"targetName\": " + FormatNullable(_targetParty == null ? null : SafeName(_targetParty)) + ",");
                builder.AppendLine("  \"attackerName\": " + FormatNullable(_attackerName) + ",");
                builder.AppendLine("  \"helperId\": " + FormatNullable(_helperParty == null ? null : SafeId(_helperParty)) + ",");
                builder.AppendLine("  \"helperName\": " + FormatNullable(_helperParty == null ? null : SafeName(_helperParty)) + ",");
                builder.AppendLine("  \"helperTeleported\": " + (_helperTeleported ? "true" : "false") + ",");
                builder.AppendLine("  \"helperJoined\": " + (_helperJoined ? "true" : "false") + ",");
                builder.AppendLine("  \"severity\": " + Float(a == null ? 0f : a.Severity) + ",");
                builder.AppendLine("  \"severityCiLow\": " + Float(a == null ? 0f : a.SeverityLow) + ",");
                builder.AppendLine("  \"severityCiHigh\": " + Float(a == null ? 0f : a.SeverityHigh) + ",");
                builder.AppendLine("  \"winProbability\": " + Float(a == null ? 0f : a.WinChance) + ",");
                builder.AppendLine("  \"winCiLow\": " + Float(a == null ? 0f : a.WinLow) + ",");
                builder.AppendLine("  \"winCiHigh\": " + Float(a == null ? 0f : a.WinHigh) + ",");
                builder.AppendLine("  \"helperStrength\": " + Float(a == null ? 0f : a.HelperStrength) + ",");
                builder.AppendLine("  \"targetStrength\": " + Float(a == null ? 0f : a.TargetStrength) + ",");
                builder.AppendLine("  \"attackerStrength\": " + Float(a == null ? 0f : a.AttackerStrength) + ",");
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

        private static string Float(float value)
        {
            return value.ToString("0.####", CultureInfo.InvariantCulture);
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
