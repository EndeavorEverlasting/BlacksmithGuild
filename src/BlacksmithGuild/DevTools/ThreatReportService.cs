using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.MapEvents;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Reports every faction or minor clan at war with the player, how many of its
    /// parties threaten player-owned parties and caravans, and which names to make
    /// peace with first. Read-only. Command: tbg.threat_report.
    /// Report: BlacksmithGuild_ThreatReport.json.
    /// </summary>
    public static class ThreatReportService
    {
        public const string NativeConsoleCommand = "tbg.threat_report";
        public const string ResultFileName = "BlacksmithGuild_ThreatReport.json";
        private const float DangerRadius = 25f;
        private const float VeryCloseRadius = 10f;

        private sealed class ThreatEntry
        {
            public string Name;
            public string Id;
            public string Kind;
            public string Leader;
            public string LeaderLocation;
            public bool IsMinor;
            public bool IsMercenary;
            public bool IsOutlaw;
            public float Strength;
            public int HostileParties;
            public int NearbyThreats;
            public int VeryCloseThreats;
            public int ActiveAttacks;
            public Clan Clan;
            public IFaction Faction;
            public readonly List<string> NearDetails = new List<string>();
            public readonly List<string> AttackDetails = new List<string>();
        }

        private sealed class AttackRecord
        {
            public string TargetName;
            public string TargetType;
            public string AttackerName;
            public string AttackerFactionName;
            public Clan AttackerClan;
            public IFaction AttackerFaction;
            public string Detail;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("threat_report", "tbg")]
        public static string ThreatReportNativeConsoleCommand(List<string> arguments)
        {
            return Run("console." + NativeConsoleCommand, out var detail)
                ? detail
                : "Threat report failed: " + detail;
        }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, NativeConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = $"TBG backend command '{name}' is not recognized.";
                return false;
            }

            return Run(string.IsNullOrWhiteSpace(source) ? "console." + name : source, out detail);
        }

        public static bool Run(string source, out string detail)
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

                var playerFaction = playerClan.Kingdom ?? (IFaction)playerClan;
                var playerParties = MobileParty.All
                    .Where(p => p != null && p.IsActive && IsPlayerOwned(p, mainHero, playerClan))
                    .ToList();

                var attacks = CollectActiveAttacks(playerParties, playerClan, out var attackedTargets);
                var entries = CollectHostileEntries(playerClan, playerFaction);
                ScoreEntries(entries, attacks, playerParties, mainHero, playerClan);

                var ordered = entries
                    .OrderByDescending(e => e.ActiveAttacks)
                    .ThenByDescending(e => e.VeryCloseThreats)
                    .ThenByDescending(e => e.NearbyThreats)
                    .ThenByDescending(e => e.IsMinor)
                    .ThenByDescending(e => e.Strength)
                    .ToList();

                var minorCount = ordered.Count(e => e.IsMinor);
                var activeCount = attacks.Count;
                var summary = BuildSummary(ordered, attacks, attackedTargets);
                WriteReport(source, playerClan, playerFaction, ordered, attacks, attackedTargets, summary);
                DebugLogger.Test("[TBG THREATS] " + summary, showInGame: false);
                if (ordered.Count > 0)
                {
                    InGameNotice.Warn(ModDisplay.CompactLine("TBG Threats", summary));
                }
                else
                {
                    InGameNotice.Info(ModDisplay.CompactLine("TBG Threats", "No hostile faction is at war with your clan."));
                }

                detail = summary;
                return true;
            }
            catch (Exception ex)
            {
                detail = "threat report failed: " + ex.Message;
                DebugLogger.Test("[TBG THREATS] " + detail, showInGame: false);
                return false;
            }
        }

        private static List<AttackRecord> CollectActiveAttacks(
            List<MobileParty> playerParties,
            Clan playerClan,
            out List<string> attackedTargets)
        {
            attackedTargets = new List<string>();
            var attacks = new List<AttackRecord>();
            foreach (var party in playerParties)
            {
                try
                {
                    var mapEvent = party.MapEvent;
                    if (mapEvent == null || mapEvent.IsFinalized || mapEvent.State == MapEventState.WaitingRemoval)
                    {
                        continue;
                    }

                    var side = party.MapEventSide;
                    var other = side?.OtherSide;
                    if (other == null)
                    {
                        continue;
                    }

                    var attackerParty = other.LeaderParty?.MobileParty;
                    var attackerClan = attackerParty?.ActualClan;
                    var attackerFaction = other.MapFaction;
                    var attackerName = TryName(attackerParty)
                        ?? TryName(attackerParty?.LeaderHero)
                        ?? TryName(attackerFaction)
                        ?? "hostile attacker";
                    var targetName = SafeName(party);
                    var targetType = DescribePartyType(party);
                    attacks.Add(new AttackRecord
                    {
                        TargetName = targetName,
                        TargetType = targetType,
                        AttackerName = attackerName,
                        AttackerFactionName = TryName(attackerFaction) ?? TryName(attackerClan) ?? attackerName,
                        AttackerClan = attackerClan,
                        AttackerFaction = attackerFaction,
                        Detail = targetType + " " + targetName + " is under attack by " + attackerName
                            + " (" + (TryName(attackerFaction) ?? TryName(attackerClan) ?? "hostile") + ")"
                    });
                    attackedTargets.Add(targetType + " " + targetName + " by " + attackerName);
                }
                catch
                {
                }
            }

            return attacks;
        }

        private static List<ThreatEntry> CollectHostileEntries(Clan playerClan, IFaction playerFaction)
        {
            var entries = new List<ThreatEntry>();
            try
            {
                foreach (var clan in Clan.All)
                {
                    if (clan == null || clan.IsEliminated || ReferenceEquals(clan, playerClan))
                    {
                        continue;
                    }

                    if (clan.IsBanditFaction)
                    {
                        continue;
                    }

                    if (!IsAtWar(playerFaction, playerClan, clan))
                    {
                        continue;
                    }

                    var isMinor = clan.IsMinorFaction || clan.Kingdom == null;
                    if (!isMinor && clan.Kingdom != null && !IsAtWar(playerFaction, playerClan, clan.Kingdom))
                    {
                        continue;
                    }

                    if (!isMinor && clan.Kingdom != null)
                    {
                        continue;
                    }

                    entries.Add(new ThreatEntry
                    {
                        Name = TryName(clan) ?? clan.StringId,
                        Id = clan.StringId ?? string.Empty,
                        Kind = DescribeClanKind(clan),
                        Leader = TryName(clan.Leader) ?? "unknown leader",
                        LeaderLocation = DescribeLocation(clan.Leader),
                        IsMinor = isMinor,
                        IsMercenary = SafeBool(() => clan.IsUnderMercenaryService),
                        IsOutlaw = SafeBool(() => clan.IsOutlaw),
                        Strength = SafeStrength(clan),
                        Clan = clan,
                        Faction = clan.MapFaction ?? clan
                    });
                }

                foreach (var kingdom in Kingdom.All)
                {
                    if (kingdom == null || kingdom.IsEliminated || kingdom.IsBanditFaction)
                    {
                        continue;
                    }

                    if (ReferenceEquals(kingdom, playerClan.Kingdom) || ReferenceEquals(kingdom, playerFaction))
                    {
                        continue;
                    }

                    if (!IsAtWar(playerFaction, playerClan, kingdom))
                    {
                        continue;
                    }

                    if (entries.Any(e => ReferenceEquals(e.Faction, kingdom) || ReferenceEquals(e.Clan?.Kingdom, kingdom)))
                    {
                        continue;
                    }

                    entries.Add(new ThreatEntry
                    {
                        Name = TryName(kingdom) ?? kingdom.StringId,
                        Id = kingdom.StringId ?? string.Empty,
                        Kind = "kingdom",
                        Leader = TryName(kingdom.Leader) ?? "unknown ruler",
                        LeaderLocation = DescribeLocation(kingdom.Leader),
                        IsMinor = false,
                        Strength = SafeStrength(kingdom),
                        Faction = kingdom
                    });
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG THREATS] hostile entry scan failed: " + ex.Message, showInGame: false);
            }

            return entries;
        }

        private static void ScoreEntries(
            List<ThreatEntry> entries,
            List<AttackRecord> attacks,
            List<MobileParty> playerParties,
            Hero mainHero,
            Clan playerClan)
        {
            foreach (var entry in entries)
            {
                try
                {
                    var hostileParties = MobileParty.All
                        .Where(p => p != null && p.IsActive
                            && !IsPlayerOwned(p, mainHero, playerClan)
                            && MatchesFaction(p, entry))
                        .ToList();
                    entry.HostileParties = hostileParties.Count;

                    foreach (var attack in attacks)
                    {
                        if (MatchesAttack(entry, attack))
                        {
                            entry.ActiveAttacks++;
                            entry.AttackDetails.Add(attack.Detail);
                        }
                    }

                    foreach (var hostile in hostileParties)
                    {
                        var nearest = playerParties
                            .Where(pp => pp != null && pp.IsActive && !ReferenceEquals(pp, hostile))
                            .Select(pp => new { Party = pp, Distance = Distance(pp, hostile) })
                            .OrderBy(x => x.Distance)
                            .FirstOrDefault();
                        if (nearest == null)
                        {
                            continue;
                        }

                        if (nearest.Distance <= DangerRadius)
                        {
                            entry.NearbyThreats++;
                            if (nearest.Distance <= VeryCloseRadius)
                            {
                                entry.VeryCloseThreats++;
                            }

                            if (entry.NearDetails.Count < 8)
                            {
                                entry.NearDetails.Add(
                                    "hostile " + SafeName(hostile) + " is "
                                    + nearest.Distance.ToString("0.#") + " units from "
                                    + DescribePartyType(nearest.Party) + " " + SafeName(nearest.Party));
                            }
                        }
                    }
                }
                catch
                {
                }
            }
        }

        private static bool MatchesFaction(MobileParty party, ThreatEntry entry)
        {
            try
            {
                if (entry.Clan != null && party.ActualClan != null && ReferenceEquals(party.ActualClan, entry.Clan))
                {
                    return true;
                }

                if (entry.Faction != null && party.MapFaction != null && ReferenceEquals(party.MapFaction, entry.Faction))
                {
                    return true;
                }
            }
            catch
            {
            }

            return false;
        }

        private static bool MatchesAttack(ThreatEntry entry, AttackRecord attack)
        {
            if (entry.Clan != null && attack.AttackerClan != null && ReferenceEquals(entry.Clan, attack.AttackerClan))
            {
                return true;
            }

            return entry.Faction != null && attack.AttackerFaction != null
                && ReferenceEquals(entry.Faction, attack.AttackerFaction);
        }

        private static string BuildSummary(
            List<ThreatEntry> ordered,
            List<AttackRecord> attacks,
            List<string> attackedTargets)
        {
            var parts = new List<string>();
            if (ordered.Count == 0)
            {
                parts.Add("no hostile faction is at war with your clan");
            }
            else
            {
                var minor = ordered.Where(e => e.IsMinor).ToList();
                parts.Add($"hostile factions at war: {ordered.Count}; minor clans: {minor.Count}");
                var peace = ordered.Select(e =>
                {
                    var flags = new List<string>();
                    if (e.ActiveAttacks > 0)
                    {
                        flags.Add("active attacks " + e.ActiveAttacks);
                    }

                    if (e.VeryCloseThreats > 0)
                    {
                        flags.Add("very close " + e.VeryCloseThreats);
                    }
                    else if (e.NearbyThreats > 0)
                    {
                        flags.Add("nearby " + e.NearbyThreats);
                    }

                    var flagText = flags.Count == 0 ? "no attack observed" : string.Join(", ", flags);
                    return e.Name + " (" + e.Kind + ", " + flagText + ")";
                }).ToList();
                parts.Add("make peace with: " + string.Join("; ", peace));
            }

            if (attacks.Count > 0)
            {
                parts.Add("active attacks: " + string.Join("; ", attackedTargets));
            }

            return string.Join(". ", parts) + ".";
        }

        private static void WriteReport(
            string source,
            Clan playerClan,
            IFaction playerFaction,
            List<ThreatEntry> entries,
            List<AttackRecord> attacks,
            List<string> attackedTargets,
            string summary)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schema\": \"tbg.threat-report/v1\",");
                sb.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                sb.AppendLine($"  \"source\": \"{Escape(source)}\",");
                sb.AppendLine($"  \"playerClan\": \"{Escape(TryName(playerClan) ?? playerClan.StringId ?? string.Empty)}\",");
                sb.AppendLine($"  \"playerFaction\": \"{Escape(TryName(playerFaction) ?? string.Empty)}\",");
                sb.AppendLine($"  \"summary\": \"{Escape(summary)}\",");
                sb.AppendLine($"  \"minorClanCount\": {entries.Count(e => e.IsMinor)},");
                sb.AppendLine($"  \"hostileFactionCount\": {entries.Count},");
                sb.AppendLine("  \"makePeaceWith\": " + ToJsonList(entries.Select(e => e.Name + " (" + e.Kind + ")").ToList()) + ",");
                sb.AppendLine("  \"activeAttacks\": " + ToJsonList(attacks.Select(a => a.Detail).ToList()) + ",");
                sb.AppendLine("  \"attackedPlayerParties\": " + ToJsonList(attackedTargets) + ",");
                sb.AppendLine("  \"factions\": [");
                for (var i = 0; i < entries.Count; i++)
                {
                    var e = entries[i];
                    sb.AppendLine("    {");
                    sb.AppendLine($"      \"name\": \"{Escape(e.Name)}\",");
                    sb.AppendLine($"      \"id\": \"{Escape(e.Id)}\",");
                    sb.AppendLine($"      \"kind\": \"{Escape(e.Kind)}\",");
                    sb.AppendLine($"      \"isMinorClan\": {(e.IsMinor ? "true" : "false")},");
                    sb.AppendLine($"      \"isMercenary\": {(e.IsMercenary ? "true" : "false")},");
                    sb.AppendLine($"      \"isOutlaw\": {(e.IsOutlaw ? "true" : "false")},");
                    sb.AppendLine($"      \"leader\": \"{Escape(e.Leader)}\",");
                    sb.AppendLine($"      \"leaderLocation\": \"{Escape(e.LeaderLocation)}\",");
                    sb.AppendLine($"      \"strength\": {e.Strength.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture)},");
                    sb.AppendLine($"      \"hostileParties\": {e.HostileParties},");
                    sb.AppendLine($"      \"nearbyThreats\": {e.NearbyThreats},");
                    sb.AppendLine($"      \"veryCloseThreats\": {e.VeryCloseThreats},");
                    sb.AppendLine($"      \"activeAttacks\": {e.ActiveAttacks},");
                    sb.AppendLine("      \"nearDetails\": " + ToJsonList(e.NearDetails) + ",");
                    sb.AppendLine("      \"attackDetails\": " + ToJsonList(e.AttackDetails));
                    sb.AppendLine("    }" + (i + 1 < entries.Count ? "," : string.Empty));
                }

                sb.AppendLine("  ]");
                sb.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, ResultFileName), sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG THREATS] write report failed: " + ex.Message, showInGame: false);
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

        private static bool IsAtWar(IFaction playerFaction, Clan playerClan, IFaction other)
        {
            if (other == null)
            {
                return false;
            }

            try
            {
                if (ReferenceEquals(playerFaction, other) || ReferenceEquals(playerClan, other))
                {
                    return false;
                }

                if (FactionManager.IsAtWarAgainstFaction(playerFaction, other)
                    || FactionManager.IsAtWarAgainstFaction(other, playerFaction)
                    || FactionManager.IsAtWarAgainstFaction(playerClan, other)
                    || FactionManager.IsAtWarAgainstFaction(other, playerClan))
                {
                    return true;
                }

                return playerFaction.IsAtWarWith(other)
                    || other.IsAtWarWith(playerFaction)
                    || playerClan.IsAtWarWith(other);
            }
            catch
            {
                return false;
            }
        }

        private static string DescribeClanKind(Clan clan)
        {
            try
            {
                if (clan.IsBanditFaction)
                {
                    return "bandit faction";
                }

                if (clan.IsOutlaw)
                {
                    return clan.IsMinorFaction ? "minor outlaw clan" : "outlaw clan";
                }

                if (clan.IsUnderMercenaryService)
                {
                    return clan.IsMinorFaction ? "minor mercenary clan" : "mercenary clan";
                }

                if (clan.IsMinorFaction)
                {
                    return "minor clan";
                }

                if (clan.Kingdom == null)
                {
                    return "independent clan";
                }
            }
            catch
            {
            }

            return "clan";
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
                if (leader != null && mainHero != null
                    && (ReferenceEquals(leader, mainHero.Spouse)
                        || (mainHero.Children != null && mainHero.Children.Contains(leader))))
                {
                    return "family party";
                }

                if (leader != null && leader.IsPlayerCompanion)
                {
                    return "companion party";
                }
            }
            catch
            {
            }

            return party != null && ReferenceEquals(party, MobileParty.MainParty) ? "main party" : "player party";
        }

        private static string DescribeLocation(Hero hero)
        {
            try
            {
                if (hero == null)
                {
                    return "unknown";
                }

                if (hero.CurrentSettlement != null)
                {
                    return TryName(hero.CurrentSettlement) ?? hero.CurrentSettlement.StringId ?? "settlement";
                }

                if (hero.PartyBelongedTo != null)
                {
                    return "with " + SafeName(hero.PartyBelongedTo);
                }

                if (hero.HomeSettlement != null)
                {
                    return TryName(hero.HomeSettlement) ?? hero.HomeSettlement.StringId ?? "home settlement";
                }
            }
            catch
            {
            }

            return "unknown";
        }

        private static float Distance(MobileParty a, MobileParty b)
        {
            try
            {
                return a.GetPosition2D.Distance(b.GetPosition2D);
            }
            catch
            {
                return float.MaxValue;
            }
        }

        private static string SafeName(MobileParty party)
        {
            return TryName(party) ?? party?.StringId ?? "party";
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

        private static float SafeStrength(IFaction faction)
        {
            try
            {
                return faction?.CurrentTotalStrength ?? 0f;
            }
            catch
            {
                return 0f;
            }
        }

        private static bool SafeBool(Func<bool> getter)
        {
            try
            {
                return getter();
            }
            catch
            {
                return false;
            }
        }

        private static string ToJsonList(List<string> values)
        {
            if (values == null || values.Count == 0)
            {
                return "[]";
            }

            return "[" + string.Join(", ", values.Select(v => "\"" + Escape(v) + "\"")) + "]";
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
