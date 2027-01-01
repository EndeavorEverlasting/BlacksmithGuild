using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.MapTrade;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Party.PartyComponents;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Live test entry points:
    ///   tbg.test_party_attack [playerParty] [attackerParty]
    ///     Creates a real hostile MapEvent against a player-owned party or caravan.
    ///     PartyRescueService must then teleport the main party and start auto-travel.
    ///   tbg.test_execution [protectedHero]
    ///     Calls the native execution action against a protected clan member. The
    ///     ClanProtectionService prefix must block it and leave the hero alive.
    /// Reports:
    ///   BlacksmithGuild_PartyAttackTest.json
    ///   BlacksmithGuild_ExecutionProtectionTest.json
    /// </summary>
    public static class LiveVerificationService
    {
        public const string TestPartyAttackCommand = "tbg.test_party_attack";
        public const string TestExecutionCommand = "tbg.test_execution";
        public const string PartyAttackReportFileName = "BlacksmithGuild_PartyAttackTest.json";
        public const string ExecutionTestReportFileName = "BlacksmithGuild_ExecutionProtectionTest.json";

        [CommandLineFunctionality.CommandLineArgumentFunction("test_party_attack", "tbg")]
        public static string TestPartyAttackNativeConsoleCommand(List<string> arguments)
        {
            return TryRunPartyAttack(arguments, "console." + TestPartyAttackCommand, out var detail)
                ? detail
                : "Party attack test failed: " + detail;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("test_execution", "tbg")]
        public static string TestExecutionNativeConsoleCommand(List<string> arguments)
        {
            return TryRunExecutionTest(arguments, "console." + TestExecutionCommand, out var detail)
                ? detail
                : "Execution test failed: " + detail;
        }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, TestPartyAttackCommand, StringComparison.OrdinalIgnoreCase)
                || string.Equals(name, TestExecutionCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (string.Equals(name, TestPartyAttackCommand, StringComparison.OrdinalIgnoreCase))
            {
                return TryRunPartyAttack(arguments, source, out detail);
            }

            if (string.Equals(name, TestExecutionCommand, StringComparison.OrdinalIgnoreCase))
            {
                return TryRunExecutionTest(arguments, source, out detail);
            }

            detail = $"TBG backend command '{name}' is not recognized.";
            return false;
        }

        public static bool TryRunPartyAttack(List<string> arguments, string source, out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    detail = "campaign is not ready; load a save first";
                    return false;
                }

                var mainHero = Hero.MainHero;
                var playerClan = Clan.PlayerClan ?? mainHero.Clan;
                if (playerClan == null)
                {
                    detail = "player clan is not available";
                    return false;
                }

                var values = CleanArguments(arguments);
                var target = values.Count > 0
                    ? FindTargetParty(values[0], mainHero, playerClan)
                    : null;
                if (target == null && values.Count == 0)
                {
                    target = MobileParty.All
                        .Where(p => p != null && p.IsActive && !ReferenceEquals(p, MobileParty.MainParty)
                            && IsPlayerOwned(p, mainHero, playerClan) && p.MapEvent == null)
                        .OrderByDescending(p => p.IsCaravan)
                        .FirstOrDefault();
                }

                var dispatchedCaravan = false;
                if (target == null && values.Count == 0)
                {
                    if (KingdomTradeCircuitService.DispatchCaravans(1, out var dispatchDetail))
                    {
                        dispatchedCaravan = true;
                        target = MobileParty.All
                            .Where(p => p != null && p.IsActive && !ReferenceEquals(p, MobileParty.MainParty)
                                && IsPlayerOwned(p, mainHero, playerClan) && p.IsCaravan && p.MapEvent == null)
                            .OrderByDescending(p => p.StringId)
                            .FirstOrDefault();
                    }
                    else
                    {
                        DebugLogger.Test("[TBG TEST] caravan dispatch fallback: " + dispatchDetail, showInGame: false);
                    }
                }

                if (target == null)
                {
                    detail = values.Count > 0
                        ? $"player party or caravan '{values[0]}' was not found"
                        : "no player-owned party or caravan is available; create a caravan first";
                    return false;
                }

                if (target.MapEvent != null && !target.MapEvent.IsFinalized)
                {
                    detail = $"player party or caravan '{SafeName(target)}' is already in a hostile MapEvent";
                    return false;
                }

                var attacker = values.Count > 1
                    ? FindAttackerParty(values[1], target, mainHero, playerClan)
                    : FindAttackerParty(mainHero, playerClan, target);
                var createdAttacker = false;
                if (attacker == null)
                {
                    attacker = CreateTemporaryLooter(target, out var createDetail);
                    createdAttacker = attacker != null;
                    if (attacker == null)
                    {
                        detail = "no hostile attacker was available and temporary looter creation failed: " + createDetail;
                        WritePartyAttackReport(source, target, null, false, detail, dispatchedCaravan, false);
                        return false;
                    }
                }

                var main = MobileParty.MainParty;
                var mainDistanceBefore = Distance(main, target);
                var targetName = SafeName(target);
                var targetType = target.IsCaravan ? "caravan" : "party";
                var attackerName = SafeName(attacker);
                var attackerFaction = TryName(attacker.MapFaction) ?? TryName(attacker.ActualClan) ?? "hostile";
                var moveDetail = MoveAttackerOntoTarget(attacker, target);
                if (!string.IsNullOrWhiteSpace(moveDetail))
                {
                    DebugLogger.Test("[TBG TEST] attacker position: " + moveDetail, showInGame: false);
                }

                var existingEvent = target.MapEvent;
                if (existingEvent == null || existingEvent.IsFinalized)
                {
                    StartBattleAction.ApplyStartBattle(attacker, target);
                }

                var mapEventCreated = target.MapEvent != null && !target.MapEvent.IsFinalized;
                if (!mapEventCreated)
                {
                    try
                    {
                        EncounterManager.StartPartyEncounter(attacker.Party, target.Party);
                        mapEventCreated = target.MapEvent != null && !target.MapEvent.IsFinalized;
                    }
                    catch (Exception ex)
                    {
                        DebugLogger.Test("[TBG TEST] EncounterManager fallback failed: " + ex.Message, showInGame: false);
                    }
                }

                var detailText = mapEventCreated
                    ? $"created hostile attack: {attackerName} ({attackerFaction}) attacked {targetType} {targetName}; main party was {mainDistanceBefore.ToString("0.#", CultureInfo.InvariantCulture)} units away; temporaryAttacker={createdAttacker}; mainPartyDistanceToTarget={Distance(MobileParty.MainParty, target).ToString("0.#", CultureInfo.InvariantCulture)}"
                    : $"battle did not start: {attackerName} could not create a MapEvent against {targetType} {targetName}";
                WritePartyAttackReport(source, target, attacker, mapEventCreated, detailText, dispatchedCaravan, createdAttacker);
                DebugLogger.Test("[TBG TEST] " + detailText, showInGame: false);
                InGameNotice.Info(ModDisplay.CompactLine("TBG Test", detailText));
                detail = detailText;
                return mapEventCreated;
            }
            catch (Exception ex)
            {
                detail = "party attack test exception: " + ex.Message;
                DebugLogger.Test("[TBG TEST] " + detail, showInGame: false);
                return false;
            }
        }

        public static bool TryRunExecutionTest(List<string> arguments, string source, out string detail)
        {
            detail = null;
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null)
                {
                    detail = "campaign is not ready; load a save first";
                    return false;
                }

                var mainHero = Hero.MainHero;
                var playerClan = Clan.PlayerClan ?? mainHero.Clan;
                if (playerClan == null)
                {
                    detail = "player clan is not available";
                    return false;
                }

                var values = CleanArguments(arguments);
                Hero victim = null;
                var spawnedForTest = false;
                if (values.Count > 0)
                {
                    victim = ResolveHero(values[0], playerClan);
                }

                if (victim == null && values.Count == 0)
                {
                    victim = CreateTemporaryProtectedHero(mainHero, playerClan, out var spawnDetail);
                    spawnedForTest = victim != null;
                    if (victim == null)
                    {
                        detail = "could not create a protected test clan member: " + spawnDetail;
                        return false;
                    }
                }

                if (victim == null)
                {
                    detail = $"protected hero '{values[0]}' was not found";
                    return false;
                }

                ClanProtectionService.ShouldProtect(victim, out var protectedReason);
                var blockedBefore = ClanProtectionService.BlockedCount;
                var wasAlive = victim.IsAlive;
                var victimName = SafeHeroName(victim);
                var victimId = victim.StringId ?? string.Empty;
                KillCharacterAction.ApplyByExecution(victim, mainHero, false, true);
                var blockedAfter = ClanProtectionService.BlockedCount;
                var aliveAfter = victim.IsAlive;
                var patchBlocked = blockedAfter > blockedBefore;
                var protectedOk = wasAlive && aliveAfter && patchBlocked;
                var detailText = protectedOk
                    ? $"execution attempt on protected clan member {victimName} ({victimId}) was blocked; aliveBefore={wasAlive}, aliveAfter={aliveAfter}, blocked {blockedBefore}->{blockedAfter}, reason={protectedReason ?? "unknown"}"
                    : $"execution attempt on {victimName} ({victimId}) was NOT confirmed blocked; aliveBefore={wasAlive}, aliveAfter={aliveAfter}, blocked {blockedBefore}->{blockedAfter}, reason={protectedReason ?? "unknown"}";
                WriteExecutionTestReport(source, victim, blockedBefore, blockedAfter, wasAlive, aliveAfter, protectedReason, protectedOk, spawnedForTest, detailText);
                DebugLogger.Test("[TBG TEST] " + detailText, showInGame: false);
                if (protectedOk)
                {
                    InGameNotice.Success(ModDisplay.CompactLine("TBG Protect Test", detailText));
                }
                else
                {
                    InGameNotice.Fail(ModDisplay.CompactLine("TBG Protect Test", detailText));
                }

                detail = detailText;
                return protectedOk;
            }
            catch (Exception ex)
            {
                detail = "execution test exception: " + ex.Message;
                DebugLogger.Test("[TBG TEST] " + detail, showInGame: false);
                return false;
            }
        }

        private static MobileParty FindTargetParty(string query, Hero mainHero, Clan playerClan)
        {
            var normalized = (query ?? string.Empty).Trim();
            foreach (var party in MobileParty.All)
            {
                if (party == null || !party.IsActive || ReferenceEquals(party, MobileParty.MainParty)
                    || !IsPlayerOwned(party, mainHero, playerClan))
                {
                    continue;
                }

                if (string.Equals(party.StringId, normalized, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(SafeName(party), normalized, StringComparison.OrdinalIgnoreCase)
                    || SafeName(party).IndexOf(normalized, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    return party;
                }
            }

            return null;
        }

        private static MobileParty FindAttackerParty(Hero mainHero, Clan playerClan, MobileParty target)
        {
            try
            {
                var bandit = MobileParty.All
                    .Where(p => p != null && p.IsActive && !ReferenceEquals(p, target)
                        && !ReferenceEquals(p, MobileParty.MainParty)
                        && !IsPlayerOwned(p, mainHero, playerClan)
                        && p.IsBandit && p.MapEvent == null)
                    .OrderBy(p => Distance(p, target))
                    .FirstOrDefault();
                if (bandit != null)
                {
                    return bandit;
                }

                return MobileParty.All
                    .Where(p => p != null && p.IsActive && !ReferenceEquals(p, target)
                        && !ReferenceEquals(p, MobileParty.MainParty)
                        && !IsPlayerOwned(p, mainHero, playerClan)
                        && p.MapEvent == null
                        && IsHostileToPlayer(p, mainHero, playerClan))
                    .OrderBy(p => Distance(p, target))
                    .FirstOrDefault();
            }
            catch
            {
                return null;
            }
        }

        private static MobileParty FindAttackerParty(string query, MobileParty target, Hero mainHero, Clan playerClan)
        {
            var normalized = (query ?? string.Empty).Trim();
            foreach (var party in MobileParty.All)
            {
                if (party == null || !party.IsActive || ReferenceEquals(party, target)
                    || ReferenceEquals(party, MobileParty.MainParty)
                    || IsPlayerOwned(party, mainHero, playerClan))
                {
                    continue;
                }

                if (string.Equals(party.StringId, normalized, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(SafeName(party), normalized, StringComparison.OrdinalIgnoreCase)
                    || SafeName(party).IndexOf(normalized, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    return party;
                }
            }

            return null;
        }

        private static MobileParty CreateTemporaryLooter(MobileParty target, out string detail)
        {
            detail = null;
            try
            {
                var banditClan = Clan.BanditFactions?
                    .FirstOrDefault(c => c != null && c.DefaultPartyTemplate != null)
                    ?? Clan.BanditFactions?.FirstOrDefault();
                if (banditClan == null)
                {
                    detail = "no bandit clan is available";
                    return null;
                }

                var related = target.CurrentSettlement ?? target.HomeSettlement
                    ?? Settlement.All
                        .Where(s => s != null && (s.IsTown || s.IsVillage))
                        .OrderBy(s => Distance(target, s))
                        .FirstOrDefault();
                var party = BanditPartyComponent.CreateLooterParty(
                    "tbg_test_looter_" + DateTime.UtcNow.Ticks.ToString(CultureInfo.InvariantCulture),
                    banditClan,
                    related,
                    false,
                    banditClan.DefaultPartyTemplate,
                    target.Position);
                if (party == null)
                {
                    detail = "BanditPartyComponent.CreateLooterParty returned null";
                    return null;
                }

                detail = "created looter party " + SafeName(party);
                return party;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return null;
            }
        }

        private static string MoveAttackerOntoTarget(MobileParty attacker, MobileParty target)
        {
            try
            {
                attacker.SetMoveModeHold();
                attacker.Position = target.Position;
                attacker.SetMoveModeHold();
                return "moved " + SafeName(attacker) + " to " + SafeName(target);
            }
            catch (Exception ex)
            {
                try
                {
                    attacker.SetPositionAfterMapChange(target.Position);
                    attacker.SetMoveModeHold();
                    return "moved via SetPositionAfterMapChange: " + SafeName(attacker);
                }
                catch (Exception inner)
                {
                    return "position update failed: " + ex.Message + " / " + inner.Message;
                }
            }
        }

        private static bool IsHostileToPlayer(MobileParty party, Hero mainHero, Clan playerClan)
        {
            try
            {
                if (party == null || party.MapFaction == null)
                {
                    return false;
                }

                if (party.IsBandit)
                {
                    return true;
                }

                var playerFaction = playerClan.Kingdom ?? (IFaction)playerClan;
                return FactionManager.IsAtWarAgainstFaction(playerFaction, party.MapFaction)
                    || FactionManager.IsAtWarAgainstFaction(party.MapFaction, playerFaction)
                    || playerFaction.IsAtWarWith(party.MapFaction)
                    || party.MapFaction.IsAtWarWith(playerFaction)
                    || playerClan.IsAtWarWith(party.MapFaction);
            }
            catch
            {
                return false;
            }
        }

        private static Hero CreateTemporaryProtectedHero(Hero mainHero, Clan playerClan, out string detail)
        {
            detail = null;
            try
            {
                var template = CharacterObject.Find("spc_wanderer_empire_10")
                    ?? CharacterObject.Find("spc_wanderer_empire_0");
                if (template == null)
                {
                    detail = "no wanderer template is available";
                    return null;
                }

                var born = mainHero.CurrentSettlement ?? mainHero.HomeSettlement
                    ?? Settlement.All.FirstOrDefault();
                var hero = HeroCreator.CreateSpecialHero(template, born, playerClan, null, 20);
                if (hero == null)
                {
                    detail = "HeroCreator.CreateSpecialHero returned null";
                    return null;
                }

                if (!ReferenceEquals(hero.Clan, playerClan))
                {
                    try
                    {
                        AddCompanionAction.Apply(playerClan, hero);
                    }
                    catch
                    {
                    }
                }

                if (!ReferenceEquals(hero.Clan, playerClan))
                {
                    try
                    {
                        hero.Clan = playerClan;
                    }
                    catch
                    {
                    }
                }

                try
                {
                    hero.SetHasMet();
                }
                catch
                {
                }

                detail = "spawned protected test hero " + SafeHeroName(hero);
                return hero;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return null;
            }
        }

        private static Hero ResolveHero(string query, Clan playerClan)
        {
            var normalized = (query ?? string.Empty).Trim();
            foreach (var hero in Hero.AllAliveHeroes)
            {
                if (hero == null || !hero.IsAlive)
                {
                    continue;
                }

                if (string.Equals(hero.StringId, normalized, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(SafeHeroName(hero), normalized, StringComparison.OrdinalIgnoreCase)
                    || SafeHeroName(hero).IndexOf(normalized, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    return hero;
                }
            }

            try
            {
                return playerClan.Heroes?.FirstOrDefault(h => h != null && h.IsAlive
                    && (string.Equals(h.StringId, normalized, StringComparison.OrdinalIgnoreCase)
                        || SafeHeroName(h).IndexOf(normalized, StringComparison.OrdinalIgnoreCase) >= 0));
            }
            catch
            {
                return null;
            }
        }

        private static bool IsPlayerOwned(MobileParty party, Hero mainHero, Clan playerClan)
        {
            try
            {
                if (party.ActualClan != null && ReferenceEquals(party.ActualClan, playerClan))
                {
                    return true;
                }

                if (party.Owner != null && (ReferenceEquals(party.Owner, mainHero) || ReferenceEquals(party.Owner.Clan, playerClan)))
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

        private static List<string> CleanArguments(List<string> arguments)
        {
            var values = new List<string>();
            if (arguments == null)
            {
                return values;
            }

            foreach (var argument in arguments)
            {
                if (!string.IsNullOrWhiteSpace(argument))
                {
                    values.Add(argument.Trim());
                }
            }

            return values;
        }

        private static void WritePartyAttackReport(
            string source,
            MobileParty target,
            MobileParty attacker,
            bool mapEventCreated,
            string detail,
            bool dispatchedCaravan,
            bool createdAttacker)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": \"tbg.party-attack-test/v1\",");
                sb.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                sb.AppendLine($"  \"source\": \"{Escape(source)}\",");
                sb.AppendLine($"  \"targetId\": \"{Escape(target?.StringId ?? string.Empty)}\",");
                sb.AppendLine($"  \"targetName\": \"{Escape(target == null ? string.Empty : SafeName(target))}\",");
                sb.AppendLine($"  \"targetType\": \"{Escape(target != null && target.IsCaravan ? "caravan" : "party")}\",");
                sb.AppendLine($"  \"attackerId\": \"{Escape(attacker?.StringId ?? string.Empty)}\",");
                sb.AppendLine($"  \"attackerName\": \"{Escape(attacker == null ? string.Empty : SafeName(attacker))}\",");
                sb.AppendLine($"  \"attackerFaction\": \"{Escape(attacker == null ? string.Empty : (TryName(attacker.MapFaction) ?? TryName(attacker.ActualClan) ?? string.Empty))}\",");
                sb.AppendLine($"  \"mapEventCreated\": {(mapEventCreated ? "true" : "false")},");
                sb.AppendLine($"  \"mainDistanceToTarget\": {Distance(MobileParty.MainParty, target).ToString("0.##", CultureInfo.InvariantCulture)},");
                sb.AppendLine($"  \"dispatchedCaravan\": {(dispatchedCaravan ? "true" : "false")},");
                sb.AppendLine($"  \"createdAttacker\": {(createdAttacker ? "true" : "false")},");
                sb.AppendLine($"  \"detail\": \"{Escape(detail ?? string.Empty)}\"");
                sb.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, PartyAttackReportFileName), sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG TEST] write party attack report failed: " + ex.Message, showInGame: false);
            }
        }

        private static void WriteExecutionTestReport(
            string source,
            Hero victim,
            int blockedBefore,
            int blockedAfter,
            bool aliveBefore,
            bool aliveAfter,
            string protectedReason,
            bool protectedOk,
            bool spawnedForTest,
            string detail)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": \"tbg.execution-protection-test/v1\",");
                sb.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                sb.AppendLine($"  \"source\": \"{Escape(source)}\",");
                sb.AppendLine($"  \"victimId\": \"{Escape(victim?.StringId ?? string.Empty)}\",");
                sb.AppendLine($"  \"victimName\": \"{Escape(victim == null ? string.Empty : SafeHeroName(victim))}\",");
                sb.AppendLine($"  \"victimClan\": \"{Escape(TryName(victim?.Clan) ?? string.Empty)}\",");
                sb.AppendLine($"  \"protectedReason\": \"{Escape(protectedReason ?? string.Empty)}\",");
                sb.AppendLine($"  \"blockedBefore\": {blockedBefore},");
                sb.AppendLine($"  \"blockedAfter\": {blockedAfter},");
                sb.AppendLine($"  \"aliveBefore\": {(aliveBefore ? "true" : "false")},");
                sb.AppendLine($"  \"aliveAfter\": {(aliveAfter ? "true" : "false")},");
                sb.AppendLine($"  \"patchBlocked\": {(blockedAfter > blockedBefore ? "true" : "false")},");
                sb.AppendLine($"  \"protected\": {(protectedOk ? "true" : "false")},");
                sb.AppendLine($"  \"spawnedForTest\": {(spawnedForTest ? "true" : "false")},");
                sb.AppendLine($"  \"patchApplied\": {(ClanProtectionService.IsApplied ? "true" : "false")},");
                sb.AppendLine($"  \"detail\": \"{Escape(detail ?? string.Empty)}\"");
                sb.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, ExecutionTestReportFileName), sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG TEST] write execution test report failed: " + ex.Message, showInGame: false);
            }
        }

        private static string SafeName(MobileParty party)
        {
            try
            {
                return party?.Name?.ToString() ?? party?.StringId ?? "party";
            }
            catch
            {
                return "party";
            }
        }

        private static string SafeHeroName(Hero hero)
        {
            try
            {
                return hero?.Name?.ToString() ?? hero?.StringId ?? "hero";
            }
            catch
            {
                return "hero";
            }
        }

        private static string TryName(object value)
        {
            try
            {
                if (value == null)
                {
                    return null;
                }

                var nameProperty = value.GetType().GetProperty("Name");
                var name = nameProperty?.GetValue(value)?.ToString();
                return string.IsNullOrWhiteSpace(name) ? null : name;
            }
            catch
            {
                return null;
            }
        }

        private static float Distance(MobileParty a, MobileParty b)
        {
            try
            {
                if (a == null || b == null)
                {
                    return float.MaxValue;
                }

                return a.GetPosition2D.Distance(b.GetPosition2D);
            }
            catch
            {
                return float.MaxValue;
            }
        }

        private static float Distance(MobileParty party, Settlement settlement)
        {
            try
            {
                if (party == null || settlement == null)
                {
                    return float.MaxValue;
                }

                return party.GetPosition2D.Distance(settlement.GetPosition2D);
            }
            catch
            {
                return float.MaxValue;
            }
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
    }
}
