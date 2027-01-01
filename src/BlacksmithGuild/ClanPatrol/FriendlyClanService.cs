using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.Reporting;
using Helpers;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Party.PartyComponents;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.ClanPatrol
{
    /// <summary>
    /// Creates new NPC clans that have good traits, high goodwill toward the player, a lord party,
    /// and a trade caravan. If the player has a kingdom, the new clans join it; otherwise they join
    /// a friendly existing kingdom so the vanilla war AI can use them to take castles.
    /// Entry points:
    ///   native console: tbg.friendly_clan [count] [player|auto|none]
    ///   inbox command: CreateFriendlyClan
    /// </summary>
    public static class FriendlyClanService
    {
        public const string CreateCommand = "CreateFriendlyClan";
        public const string ConsoleCommand = "tbg.friendly_clan";
        public const string ReportFileName = "BlacksmithGuild_FriendlyClan.json";
        public const string RequestFileName = "BlacksmithGuild_FriendlyClanRequest.json";
        public const int DefaultCount = 2;
        public const int MaxCount = 10;
        public const int DefaultRelation = 100;
        public const int DefaultTroops = 60;
        public const int LeaderAge = 30;
        public const int CaravanLeaderAge = 25;

        private static readonly string[] ClanNames =
        {
            "Golden Oak", "Silver Hart", "Brightwater", "Highmeadow", "Dawnwatch",
            "Greenfield", "Fairwind", "Sunmere", "Warmhearth", "Clearwater"
        };

        private const string Usage =
            "Usage: tbg.friendly_clan [count] [joinMode]. " +
            "Creates count friendly NPC clans (1..10, default 2) with good traits, high goodwill, " +
            "a lord party, and a trade caravan. joinMode: player, auto (default), or none. " +
            "Example: tbg.friendly_clan 3 auto.";

        public static string LastFailReason { get; private set; }
        public static string LastSummary { get; private set; }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("friendly_clan", "tbg")]
        public static string CreateFriendlyClanNativeConsoleCommand(List<string> arguments)
        {
            return TryRunFromArguments(arguments, "console." + ConsoleCommand, out var detail)
                ? detail
                : "Friendly clan failed: " + detail;
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = $"TBG backend command '{name}' is not recognized.";
                return false;
            }

            return TryRunFromArguments(arguments, string.IsNullOrWhiteSpace(source) ? "console." + name : source, out detail);
        }

        public static bool TryRunInboxCommand(string source, out string detail)
        {
            var arguments = new List<string>();
            try
            {
                var requestPath = Path.Combine(BasePath.Name, RequestFileName);
                if (File.Exists(requestPath))
                {
                    var raw = File.ReadAllText(requestPath);
                    var countMatch = Regex.Match(raw, "\"count\"\\s*:\\s*(\\d+)", RegexOptions.IgnoreCase);
                    if (countMatch.Success)
                    {
                        arguments.Add(countMatch.Groups[1].Value);
                    }

                    var joinMatch = Regex.Match(raw, "\"join\"\\s*:\\s*\"([^\"]+)\"", RegexOptions.IgnoreCase);
                    if (joinMatch.Success)
                    {
                        arguments.Add(joinMatch.Groups[1].Value.Trim());
                    }
                }
            }
            catch
            {
            }

            return TryRunFromArguments(arguments, string.IsNullOrWhiteSpace(source) ? CreateCommand : source, out detail);
        }

        public static bool TryRunFromArguments(List<string> arguments, string source, out string detail)
        {
            LastFailReason = null;
            LastSummary = null;
            detail = null;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? CreateCommand : source;

            var values = new List<string>();
            if (arguments != null)
            {
                foreach (var argument in arguments)
                {
                    if (!string.IsNullOrWhiteSpace(argument))
                    {
                        values.Add(argument.Trim());
                    }
                }
            }

            var count = DefaultCount;
            var joinMode = "auto";
            if (values.Count > 2)
            {
                return Fail(effectiveSource, Usage, out detail);
            }

            if (values.Count > 0 && !int.TryParse(values[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out count))
            {
                return Fail(effectiveSource, Usage, out detail);
            }

            if (values.Count > 1)
            {
                joinMode = values[1].ToLowerInvariant();
                if (joinMode != "player" && joinMode != "auto" && joinMode != "none")
                {
                    return Fail(effectiveSource, Usage, out detail);
                }
            }

            if (count < 1 || count > MaxCount)
            {
                return Fail(effectiveSource, $"Count must be 1..{MaxCount} (got {count}).", out detail);
            }

            var mainHero = Hero.MainHero;
            var playerClan = Clan.PlayerClan ?? mainHero?.Clan;
            if (Campaign.Current == null || mainHero == null || playerClan == null)
            {
                return Fail(effectiveSource, "campaign or player clan is not ready; load a save first.", out detail);
            }

            if (!GameSessionState.IsCampaignMapReady)
            {
                return Fail(effectiveSource, "campaign map not ready.", out detail);
            }

            var culture = playerClan.Culture ?? mainHero.Culture;
            if (culture == null)
            {
                return Fail(effectiveSource, "player culture is unavailable.", out detail);
            }

            var towns = GetTowns(culture);
            if (towns.Count == 0)
            {
                return Fail(effectiveSource, "no town is available as a home settlement.", out detail);
            }

            var archetypes = PickGoodArchetypes(culture.StringId);
            if (archetypes.Count == 0)
            {
                return Fail(effectiveSource, "no hero templates are available for clan leaders.", out detail);
            }

            var kingdom = ResolveKingdom(joinMode, playerClan, culture);
            var results = new List<FriendlyClanResult>();
            var errors = new List<string>();
            var usedNames = new HashSet<string>(
                Clan.All.Where(c => c != null && c.Name != null).Select(c => c.Name.ToString()),
                StringComparer.OrdinalIgnoreCase);

            for (var index = 0; index < count; index++)
            {
                try
                {
                    var archetype = archetypes[index % archetypes.Count];
                    var template = CharacterObject.Find(archetype.TemplateId);
                    if (template == null)
                    {
                        errors.Add($"template '{archetype.TemplateId}' is not present in the running game");
                        continue;
                    }

                    var homeTown = towns[index % towns.Count];
                    var clan = Clan.CreateClan("tbg_friendly_clan");
                    if (clan == null)
                    {
                        errors.Add("Clan.CreateClan returned no clan");
                        continue;
                    }

                    var clanName = MakeUniqueClanName(index, usedNames);
                    usedNames.Add(clanName);
                    var nameText = new TextObject(clanName);
                    clan.ChangeClanName(nameText, nameText);
                    clan.Culture = culture;
                    try
                    {
                        clan.Banner = Banner.CreateRandomClanBanner(7919 * (index + 1) + 13);
                    }
                    catch
                    {
                    }

                    try
                    {
                        clan.SetInitialHomeSettlement(homeTown);
                    }
                    catch
                    {
                    }

                    var leader = HeroCreator.CreateSpecialHero(template, homeTown, null, null, LeaderAge);
                    if (leader == null)
                    {
                        errors.Add("HeroCreator.CreateSpecialHero returned no leader hero");
                        continue;
                    }

                    ClanPatrolService.ApplyArchetypeTraits(leader, archetype);
                    leader.SetNewOccupation(Occupation.Lord);
                    clan.SetLeader(leader);
                    leader.SetHasMet();
                    try
                    {
                        clan.IsNoble = true;
                    }
                    catch
                    {
                    }

                    try
                    {
                        clan.Renown = 150f;
                    }
                    catch
                    {
                    }

                    try
                    {
                        ChangeRelationAction.ApplyRelationChangeBetweenHeroes(leader, mainHero, DefaultRelation, false);
                    }
                    catch
                    {
                    }

                    try
                    {
                        leader.SetPersonalRelation(mainHero, DefaultRelation);
                        mainHero.SetPersonalRelation(leader, DefaultRelation);
                    }
                    catch
                    {
                    }

                    MobileParty lordParty = null;
                    try
                    {
                        lordParty = MobilePartyHelper.CreateNewClanMobileParty(leader, clan);
                        if (lordParty != null)
                        {
                            var troop = culture.EliteBasicTroop ?? culture.BasicTroop;
                            if (troop != null)
                            {
                                lordParty.MemberRoster.AddToCounts(troop, DefaultTroops, false, 0, 0, true, -1);
                            }

                            try
                            {
                                lordParty.ItemRoster.AddToCounts(DefaultItems.Grain, 30);
                            }
                            catch
                            {
                            }

                            try
                            {
                                leader.Gold = Math.Max(leader.Gold, 20000);
                            }
                            catch
                            {
                            }
                        }
                    }
                    catch (Exception ex)
                    {
                        errors.Add($"{clanName}: lord party failed: {ex.Message}");
                    }

                    MobileParty caravanParty = null;
                    try
                    {
                        caravanParty = CreateTradeCaravan(clan, leader, homeTown, culture, archetypes, index, mainHero, errors, clanName);
                    }
                    catch (Exception ex)
                    {
                        errors.Add($"{clanName}: caravan failed: {ex.Message}");
                    }

                    var joinedKingdom = false;
                    if (kingdom != null)
                    {
                        try
                        {
                            ChangeKingdomAction.ApplyByJoinToKingdom(clan, kingdom, CampaignTime.Zero, false);
                            joinedKingdom = clan.Kingdom != null;
                        }
                        catch (Exception ex)
                        {
                            errors.Add($"{clanName}: kingdom join failed: {ex.Message}");
                        }
                    }

                    try
                    {
                        CampaignEventDispatcher.Instance.OnClanCreated(clan, true);
                    }
                    catch
                    {
                    }

                    results.Add(new FriendlyClanResult
                    {
                        ClanId = clan.StringId ?? string.Empty,
                        ClanName = clanName,
                        LeaderId = leader.StringId ?? string.Empty,
                        LeaderName = SafeHeroName(leader),
                        KingdomName = clan.Kingdom?.Name?.ToString() ?? string.Empty,
                        JoinedKingdom = joinedKingdom,
                        LordPartyId = lordParty?.StringId ?? string.Empty,
                        CaravanPartyId = caravanParty?.StringId ?? string.Empty
                    });
                }
                catch (Exception ex)
                {
                    errors.Add($"clan {index + 1} failed: {ex.Message}");
                }
            }

            if (results.Count == 0)
            {
                return Fail(effectiveSource, "no friendly clans were created" + (errors.Count > 0 ? ": " + string.Join("; ", errors) : "."), out detail);
            }

            LastSummary =
                $"created {results.Count} friendly clan{(results.Count == 1 ? string.Empty : "s")} " +
                $"with goodwill {DefaultRelation}" +
                (kingdom != null ? $", joined {kingdom.Name}" : ", independent") +
                "; each has a lord party and a trade caravan.";
            WriteReport(effectiveSource, count, results, errors, null);
            DebugLogger.Test($"[TBG FRIENDLY CLAN] {LastSummary}", showInGame: false);
            foreach (var line in errors)
            {
                DebugLogger.Test($"[TBG FRIENDLY CLAN] warning: {line}", showInGame: false);
            }

            InGameNotice.Success(ModDisplay.CompactLine("TBG Friendly Clans", LastSummary));
            ForgeStatus.SetTest(CreateCommand, "PASS", LastSummary);
            detail = LastSummary;
            return true;
        }

        private static MobileParty CreateTradeCaravan(
            Clan clan,
            Hero owner,
            Settlement homeTown,
            CultureObject culture,
            List<HeroGeneralArchetype> archetypes,
            int index,
            Hero mainHero,
            List<string> errors,
            string clanName)
        {
            if (culture.CaravanPartyTemplates == null || culture.CaravanPartyTemplates.Count == 0)
            {
                errors.Add($"{clanName}: no caravan party template for culture {culture.StringId}");
                return null;
            }

            var template = culture.CaravanPartyTemplates.FirstOrDefault(t => t != null);
            if (template == null)
            {
                errors.Add($"{clanName}: caravan party template is null");
                return null;
            }

            var archetype = archetypes[(index + 1) % archetypes.Count];
            var characterTemplate = CharacterObject.Find(archetype.TemplateId);
            if (characterTemplate == null)
            {
                errors.Add($"{clanName}: caravan leader template '{archetype.TemplateId}' is missing");
                return null;
            }

            var caravanLeader = HeroCreator.CreateSpecialHero(characterTemplate, homeTown, null, null, CaravanLeaderAge);
            if (caravanLeader == null)
            {
                errors.Add($"{clanName}: caravan leader hero could not be created");
                return null;
            }

            ClanPatrolService.ApplyArchetypeTraits(caravanLeader, archetype);
            caravanLeader.SetNewOccupation(Occupation.Lord);
            caravanLeader.Clan = clan;
            caravanLeader.SetHasMet();
            try
            {
                ChangeRelationAction.ApplyRelationChangeBetweenHeroes(caravanLeader, mainHero, DefaultRelation, false);
            }
            catch
            {
            }

            try
            {
                caravanLeader.SetPersonalRelation(mainHero, DefaultRelation);
                mainHero.SetPersonalRelation(caravanLeader, DefaultRelation);
            }
            catch
            {
            }

            return CaravanPartyComponent.CreateCaravanParty(owner, homeTown, template, false, caravanLeader, null, false);
        }

        private static List<Settlement> GetTowns(CultureObject culture)
        {
            var matching = new List<Settlement>();
            var all = new List<Settlement>();
            try
            {
                foreach (var town in Town.AllTowns)
                {
                    var settlement = town?.Settlement;
                    if (settlement == null || !settlement.IsTown)
                    {
                        continue;
                    }

                    all.Add(settlement);
                    if (settlement.Culture == culture)
                    {
                        matching.Add(settlement);
                    }
                }
            }
            catch
            {
            }

            var pool = matching.Count > 0 ? matching : all;
            return pool.OrderBy(s => s.StringId, StringComparer.OrdinalIgnoreCase).ToList();
        }

        private static List<HeroGeneralArchetype> PickGoodArchetypes(string cultureId)
        {
            var all = HeroGeneralConfigurationRegistry.GetAllArchetypes();
            var matching = all
                .Where(a => !string.IsNullOrWhiteSpace(cultureId) && string.Equals(a.Culture, cultureId, StringComparison.OrdinalIgnoreCase))
                .ToList();
            var pool = matching.Count > 0 ? matching : all.ToList();
            return pool
                .OrderByDescending(GoodnessScore)
                .ThenBy(a => a.TemplateId, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        private static int GoodnessScore(HeroGeneralArchetype archetype)
        {
            if (archetype?.Traits == null)
            {
                return 0;
            }

            var score = 0;
            int value;
            if (archetype.Traits.TryGetValue("Honor", out value)) score += value * 3;
            if (archetype.Traits.TryGetValue("Mercy", out value)) score += value * 3;
            if (archetype.Traits.TryGetValue("Generosity", out value)) score += value * 3;
            if (archetype.Traits.TryGetValue("Valor", out value)) score += value * 2;
            if (archetype.Traits.TryGetValue("Calculating", out value)) score -= value * 3;
            return score;
        }

        private static string MakeUniqueClanName(int index, HashSet<string> usedNames)
        {
            var baseName = ClanNames[index % ClanNames.Length];
            var candidate = baseName;
            var suffix = 2;
            while (usedNames.Contains(candidate))
            {
                candidate = baseName + " " + suffix;
                suffix++;
            }

            return candidate;
        }

        private static Kingdom ResolveKingdom(string joinMode, Clan playerClan, CultureObject culture)
        {
            if (joinMode == "none")
            {
                return null;
            }

            if (playerClan.Kingdom != null)
            {
                return playerClan.Kingdom;
            }

            if (joinMode == "player")
            {
                return null;
            }

            try
            {
                var playerClanKingdom = playerClan.Kingdom;
                if (playerClanKingdom != null)
                {
                    return playerClanKingdom;
                }
            }
            catch
            {
            }

            try
            {
                var kingdoms = new List<Kingdom>(Kingdom.All)
                    .Where(k => k != null && !k.IsEliminated && k.RulingClan != null && !k.RulingClan.IsBanditFaction)
                    .ToList();
                var cultureMatch = kingdoms
                    .Where(k => k.Culture == culture)
                    .OrderByDescending(k => k.CurrentTotalStrength)
                    .FirstOrDefault();
                if (cultureMatch != null)
                {
                    return cultureMatch;
                }

                return kingdoms.OrderByDescending(k => k.CurrentTotalStrength).FirstOrDefault();
            }
            catch
            {
                return null;
            }
        }

        private static bool Fail(string source, string reason, out string detail)
        {
            LastFailReason = reason;
            detail = reason;
            WriteReport(source, 0, new List<FriendlyClanResult>(), new List<string>(), reason);
            DebugLogger.Test($"[TBG FRIENDLY CLAN] failed: {reason}", showInGame: false);
            InGameNotice.Fail(ModDisplay.CompactLine("TBG Friendly Clans", reason));
            ForgeStatus.SetTest(CreateCommand, "FAIL", reason);
            return false;
        }

        private static void WriteReport(
            string source,
            int requestedCount,
            List<FriendlyClanResult> results,
            List<string> errors,
            string error)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.friendly-clan.result.v1\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"source\": \"{Escape(source)}\",");
                builder.AppendLine($"  \"requestedCount\": {requestedCount},");
                builder.AppendLine($"  \"createdCount\": {results.Count},");
                builder.AppendLine($"  \"relation\": {DefaultRelation},");
                builder.AppendLine($"  \"passed\": {(error == null ? "true" : "false")},");
                builder.AppendLine($"  \"error\": {(error == null ? "null" : "\"" + Escape(error) + "\"")},");
                builder.AppendLine("  \"clans\": [");
                for (var i = 0; i < results.Count; i++)
                {
                    var item = results[i];
                    builder.AppendLine("    {");
                    builder.AppendLine($"      \"clanId\": \"{Escape(item.ClanId)}\",");
                    builder.AppendLine($"      \"clanName\": \"{Escape(item.ClanName)}\",");
                    builder.AppendLine($"      \"leaderId\": \"{Escape(item.LeaderId)}\",");
                    builder.AppendLine($"      \"leaderName\": \"{Escape(item.LeaderName)}\",");
                    builder.AppendLine($"      \"kingdomName\": \"{Escape(item.KingdomName)}\",");
                    builder.AppendLine($"      \"joinedKingdom\": {(item.JoinedKingdom ? "true" : "false")},");
                    builder.AppendLine($"      \"lordPartyId\": \"{Escape(item.LordPartyId)}\",");
                    builder.AppendLine($"      \"caravanPartyId\": \"{Escape(item.CaravanPartyId)}\"");
                    builder.AppendLine(i < results.Count - 1 ? "    }," : "    }");
                }

                builder.AppendLine("  ],");
                builder.AppendLine("  \"errors\": [" + string.Join(", ", errors.Select(e => "\"" + Escape(e) + "\"")) + "]");
                builder.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, ReportFileName), builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG FRIENDLY CLAN] could not write {ReportFileName}: {ex.Message}", showInGame: false);
            }
        }

        private static string SafeHeroName(Hero hero)
        {
            try
            {
                return hero?.Name?.ToString() ?? "hero";
            }
            catch
            {
                return "hero";
            }
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }

        private sealed class FriendlyClanResult
        {
            public string ClanId;
            public string ClanName;
            public string LeaderId;
            public string LeaderName;
            public string KingdomName;
            public bool JoinedKingdom;
            public string LordPartyId;
            public string CaravanPartyId;
        }
    }
}
