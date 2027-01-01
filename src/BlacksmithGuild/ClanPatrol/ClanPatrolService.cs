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
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.ClanPatrol
{
    /// <summary>
    /// Spawns several auto-leveled clan heroes at once and gives each a party that patrols the
    /// player clan's fiefs. Entry points:
    ///   native console: tbg.clan_patrol [count] [troopsPerParty]
    ///   inbox command: SpawnClanPatrol
    /// The patrol orders are re-issued hourly (and daily) so the parties keep guarding the fiefs.
    /// </summary>
    public static class ClanPatrolService
    {
        public const string SpawnCommand = "SpawnClanPatrol";
        public const string ConsoleCommand = "tbg.clan_patrol";
        public const string ReportFileName = "BlacksmithGuild_ClanPatrol.json";
        public const string RequestFileName = "BlacksmithGuild_ClanPatrolRequest.json";
        public const string AssignmentSyncKey = "BlacksmithGuild_ClanPatrolAssignments";
        public const int DefaultCount = 3;
        public const int MaxCount = 20;
        public const int DefaultTroopsPerParty = 20;
        public const int MaxTroopsPerParty = 100;
        public const int SpawnAge = 25;

        private const string Usage =
            "Usage: tbg.clan_patrol [count] [troopsPerParty]. " +
            "Spawns count auto-leveled clan heroes (1..20, default 3). " +
            "Each hero leads a party of troopsPerParty (1..100, default 20) that patrols one of your fiefs. " +
            "Example: tbg.clan_patrol 4 25.";

        private static List<string> _assignments = new List<string>();
        private static CampaignTime _nextMaintenance = CampaignTime.Zero;

        public static string LastFailReason { get; private set; }
        public static string LastSummary { get; private set; }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static void ResetForCampaign()
        {
            _assignments = new List<string>();
            _nextMaintenance = CampaignTime.Zero;
            LastFailReason = null;
            LastSummary = null;
        }

        public static void SyncData(IDataStore dataStore)
        {
            if (dataStore == null)
            {
                return;
            }

            dataStore.SyncData(AssignmentSyncKey, ref _assignments);
            if (_assignments == null)
            {
                _assignments = new List<string>();
            }
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("clan_patrol", "tbg")]
        public static string SpawnClanPatrolNativeConsoleCommand(List<string> arguments)
        {
            return TryRunFromArguments(arguments, "console." + ConsoleCommand, out var detail)
                ? detail
                : "Clan patrol failed: " + detail;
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

                    var troopsMatch = Regex.Match(raw, "\"troopsPerParty\"\\s*:\\s*(\\d+)", RegexOptions.IgnoreCase);
                    if (troopsMatch.Success)
                    {
                        arguments.Add(troopsMatch.Groups[1].Value);
                    }
                }
            }
            catch
            {
            }

            return TryRunFromArguments(arguments, string.IsNullOrWhiteSpace(source) ? SpawnCommand : source, out detail);
        }

        public static bool TryRunFromArguments(List<string> arguments, string source, out string detail)
        {
            LastFailReason = null;
            LastSummary = null;
            detail = null;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? SpawnCommand : source;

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
            var troopsPerParty = DefaultTroopsPerParty;
            if (values.Count > 2)
            {
                return Fail(effectiveSource, Usage, out detail);
            }

            if (values.Count > 0 && !int.TryParse(values[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out count))
            {
                return Fail(effectiveSource, Usage, out detail);
            }

            if (values.Count > 1 && !int.TryParse(values[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out troopsPerParty))
            {
                return Fail(effectiveSource, Usage, out detail);
            }

            if (count < 1 || count > MaxCount)
            {
                return Fail(effectiveSource, $"Count must be 1..{MaxCount} (got {count}).", out detail);
            }

            if (troopsPerParty < 1 || troopsPerParty > MaxTroopsPerParty)
            {
                return Fail(effectiveSource, $"Troops per party must be 1..{MaxTroopsPerParty} (got {troopsPerParty}).", out detail);
            }

            var mainHero = Hero.MainHero;
            var playerClan = Clan.PlayerClan ?? mainHero?.Clan;
            if (Campaign.Current == null || mainHero == null || playerClan == null || MobileParty.MainParty == null)
            {
                return Fail(effectiveSource, "campaign or player clan is not ready; load a save first.", out detail);
            }

            if (!GameSessionState.IsCampaignMapReady)
            {
                return Fail(effectiveSource, "campaign map not ready.", out detail);
            }

            var fiefs = GetOwnedFiefs(playerClan);
            if (fiefs.Count == 0)
            {
                return Fail(effectiveSource, "you own no town, castle, or village to patrol.", out detail);
            }

            var cultureId = playerClan.Culture?.StringId;
            var archetypes = PickPatrolArchetypes(cultureId);
            if (archetypes.Count == 0)
            {
                return Fail(effectiveSource, "no hero templates are available for patrol leaders.", out detail);
            }

            var results = new List<PatrolSpawnResult>();
            var errors = new List<string>();
            var culture = playerClan.Culture;
            var troop = culture?.EliteBasicTroop ?? culture?.BasicTroop;

            for (var index = 0; index < count; index++)
            {
                var archetype = archetypes[index % archetypes.Count];
                var fief = fiefs[index % fiefs.Count];
                try
                {
                    var template = CharacterObject.Find(archetype.TemplateId);
                    if (template == null)
                    {
                        errors.Add($"template '{archetype.TemplateId}' is not present in the running game");
                        continue;
                    }

                    var hero = HeroCreator.CreateSpecialHero(template, fief, null, null, SpawnAge);
                    if (hero == null)
                    {
                        errors.Add($"HeroCreator.CreateSpecialHero returned no hero for '{archetype.TemplateId}'");
                        continue;
                    }

                    ApplyArchetypeTraits(hero, archetype);
                    hero.SetNewOccupation(Occupation.Lord);
                    hero.Clan = playerClan;
                    hero.SetHasMet();

                    var party = MobilePartyHelper.CreateNewClanMobileParty(hero, playerClan);
                    if (party == null)
                    {
                        errors.Add($"could not create a party for {hero.Name}");
                        continue;
                    }

                    var troopsAdded = 0;
                    if (troop != null)
                    {
                        party.MemberRoster.AddToCounts(troop, troopsPerParty, false, 0, 0, true, -1);
                        troopsAdded = troopsPerParty;
                    }

                    try
                    {
                        party.ItemRoster.AddToCounts(DefaultItems.Grain, 20);
                    }
                    catch
                    {
                    }

                    try
                    {
                        hero.Gold = Math.Max(hero.Gold, 2000 + troopsPerParty * 30);
                    }
                    catch
                    {
                    }

                    var armorApplied = false;
                    try
                    {
                        var armor = HeroArmorConfigurationService.ApplyToHero(hero, effectiveSource, recordProcessed: true);
                        armorApplied = armor != null && armor.Errors.Count == 0;
                    }
                    catch
                    {
                    }

                    try
                    {
                        party.SetCustomHomeSettlement(fief);
                        party.SetMovePatrolAroundSettlement(fief, MobileParty.NavigationType.Default, false);
                    }
                    catch (Exception ex)
                    {
                        errors.Add($"patrol order failed for {hero.Name}: {ex.Message}");
                    }

                    RecordAssignment(hero.StringId, fief.StringId);
                    results.Add(new PatrolSpawnResult
                    {
                        HeroId = hero.StringId ?? string.Empty,
                        HeroName = SafeHeroName(hero),
                        TemplateId = archetype.TemplateId,
                        PartyId = party.StringId ?? string.Empty,
                        PartyName = SafePartyName(party),
                        FiefId = fief.StringId ?? string.Empty,
                        FiefName = SafeSettlementName(fief),
                        TroopsAdded = troopsAdded,
                        ArmorApplied = armorApplied
                    });
                }
                catch (Exception ex)
                {
                    errors.Add($"spawn {index + 1} failed: {ex.Message}");
                }
            }

            if (results.Count == 0)
            {
                return Fail(effectiveSource, "no patrol heroes were spawned" + (errors.Count > 0 ? ": " + string.Join("; ", errors) : "."), out detail);
            }

            // Auto-level the new clan heroes at once: match attributes/focus to the main hero and
            // pick the codified preferred perks up to their current skill level.
            var parityNote = string.Empty;
            try
            {
                var parity = CompanionProgressionParityService.TryApplyFromCommand();
                parityNote = parity == DevCommandResult.Success ? "; auto-leveled" : "; auto-level parity reported a failure";
            }
            catch (Exception ex)
            {
                parityNote = "; auto-level parity failed: " + ex.Message;
            }

            LastSummary =
                $"spawned {results.Count} clan patrol part{(results.Count == 1 ? "y" : "ies")} " +
                $"({troopsPerParty} troops each) guarding {fiefs.Count} fief{(fiefs.Count == 1 ? string.Empty : "s")}{parityNote}.";
            WriteReport(effectiveSource, count, troopsPerParty, results, errors, null);
            DebugLogger.Test($"[TBG CLAN PATROL] {LastSummary}", showInGame: false);
            foreach (var line in errors)
            {
                DebugLogger.Test($"[TBG CLAN PATROL] warning: {line}", showInGame: false);
            }

            InGameNotice.Success(ModDisplay.CompactLine("TBG Clan Patrol", LastSummary));
            ForgeStatus.SetTest(SpawnCommand, "PASS", LastSummary);
            detail = LastSummary;
            return true;
        }

        public static void OnDailyTick()
        {
            Maintain("auto:daily-tick");
        }

        public static void OnCampaignTick()
        {
            if (Campaign.Current == null || !GameSessionState.IsCampaignMapReady)
            {
                return;
            }

            if (_assignments == null || _assignments.Count == 0)
            {
                return;
            }

            if (_nextMaintenance != CampaignTime.Zero && !_nextMaintenance.IsPast)
            {
                return;
            }

            _nextMaintenance = CampaignTime.Now + CampaignTime.Hours(1f);
            Maintain("auto:hourly");
        }

        private static void Maintain(string source)
        {
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || Clan.PlayerClan == null)
                {
                    return;
                }

                if (_assignments == null || _assignments.Count == 0)
                {
                    return;
                }

                var playerClan = Clan.PlayerClan;
                var parties = new List<MobileParty>(MobileParty.All);
                var partyByHeroId = new Dictionary<string, MobileParty>(StringComparer.OrdinalIgnoreCase);
                foreach (var party in parties)
                {
                    var leader = party?.LeaderHero;
                    if (leader != null && !string.IsNullOrEmpty(leader.StringId))
                    {
                        partyByHeroId[leader.StringId] = party;
                    }
                }

                var fiefs = GetOwnedFiefs(playerClan);
                var fiefById = new Dictionary<string, Settlement>(StringComparer.OrdinalIgnoreCase);
                foreach (var fief in fiefs)
                {
                    if (!string.IsNullOrEmpty(fief.StringId))
                    {
                        fiefById[fief.StringId] = fief;
                    }
                }

                var updated = new List<string>();
                var fiefCursor = 0;
                foreach (var line in _assignments)
                {
                    if (string.IsNullOrWhiteSpace(line))
                    {
                        continue;
                    }

                    var separator = line.IndexOf('|');
                    var heroId = separator > 0 ? line.Substring(0, separator) : line;
                    var fiefId = separator > 0 ? line.Substring(separator + 1) : string.Empty;

                    MobileParty party;
                    if (!partyByHeroId.TryGetValue(heroId, out party))
                    {
                        continue;
                    }

                    var leader = party.LeaderHero;
                    if (!party.IsActive || party.IsDisbanding || leader == null || !leader.IsAlive)
                    {
                        continue;
                    }

                    if (party.Army != null || party.MapEvent != null)
                    {
                        updated.Add(heroId + "|" + fiefId);
                        continue;
                    }

                    Settlement fief;
                    if (!fiefById.TryGetValue(fiefId, out fief))
                    {
                        fief = fiefs.Count > 0 ? fiefs[fiefCursor++ % fiefs.Count] : null;
                    }

                    if (fief == null)
                    {
                        continue;
                    }

                    var needsOrder = party.DefaultBehavior != AiBehavior.PatrolAroundPoint
                        || party.TargetSettlement == null
                        || !string.Equals(party.TargetSettlement.StringId, fief.StringId, StringComparison.OrdinalIgnoreCase);
                    if (needsOrder)
                    {
                        try
                        {
                            party.SetCustomHomeSettlement(fief);
                            party.SetMovePatrolAroundSettlement(fief, MobileParty.NavigationType.Default, false);
                        }
                        catch (Exception ex)
                        {
                            DebugLogger.Test($"[TBG CLAN PATROL] re-order failed for {heroId}: {ex.Message}", showInGame: false);
                        }
                    }

                    updated.Add(heroId + "|" + fief.StringId);
                }

                if (updated.Count != _assignments.Count)
                {
                    _assignments = updated;
                }
                else
                {
                    for (var i = 0; i < updated.Count; i++)
                    {
                        if (!string.Equals(updated[i], _assignments[i], StringComparison.OrdinalIgnoreCase))
                        {
                            _assignments = updated;
                            break;
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG CLAN PATROL] maintain failed ({source}): {ex.Message}", showInGame: false);
            }
        }

        private static void RecordAssignment(string heroId, string fiefId)
        {
            if (string.IsNullOrWhiteSpace(heroId))
            {
                return;
            }

            if (_assignments == null)
            {
                _assignments = new List<string>();
            }

            var prefix = heroId + "|";
            _assignments.RemoveAll(line => line != null && line.StartsWith(prefix, StringComparison.OrdinalIgnoreCase));
            _assignments.Add(prefix + (fiefId ?? string.Empty));
        }

        private static List<Settlement> GetOwnedFiefs(Clan playerClan)
        {
            var townsAndCastles = new List<Settlement>();
            var villages = new List<Settlement>();
            try
            {
                foreach (var settlement in new List<Settlement>(Settlement.All))
                {
                    if (settlement == null || settlement.OwnerClan != playerClan)
                    {
                        continue;
                    }

                    if (settlement.IsTown || settlement.IsCastle)
                    {
                        townsAndCastles.Add(settlement);
                    }
                    else if (settlement.IsVillage)
                    {
                        villages.Add(settlement);
                    }
                }
            }
            catch
            {
            }

            var ordered = townsAndCastles.OrderBy(s => s.StringId, StringComparer.OrdinalIgnoreCase).ToList();
            ordered.AddRange(villages.OrderBy(s => s.StringId, StringComparer.OrdinalIgnoreCase));
            return ordered;
        }

        private static List<HeroGeneralArchetype> PickPatrolArchetypes(string cultureId)
        {
            var all = HeroGeneralConfigurationRegistry.GetAllArchetypes();
            var matching = all
                .Where(a => !string.IsNullOrWhiteSpace(cultureId) && string.Equals(a.Culture, cultureId, StringComparison.OrdinalIgnoreCase))
                .ToList();
            var pool = matching.Count > 0 ? matching : all.ToList();
            return pool
                .OrderByDescending(CombatScore)
                .ThenBy(a => a.TemplateId, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        private static int CombatScore(HeroGeneralArchetype archetype)
        {
            if (archetype == null || archetype.Skills == null)
            {
                return 0;
            }

            var score = 0;
            int value;
            if (archetype.Skills.TryGetValue("OneHanded", out value)) score += value;
            if (archetype.Skills.TryGetValue("Polearm", out value)) score += value;
            if (archetype.Skills.TryGetValue("Bow", out value)) score += value;
            if (archetype.Skills.TryGetValue("Riding", out value)) score += value;
            if (archetype.Skills.TryGetValue("Leadership", out value)) score += value;
            if (archetype.Skills.TryGetValue("Tactics", out value)) score += value;
            return score;
        }

        internal static TraitObject FindTrait(string key)
        {
            switch ((key ?? string.Empty).ToLowerInvariant())
            {
                case "valor": return DefaultTraits.Valor;
                case "honor": return DefaultTraits.Honor;
                case "mercy": return DefaultTraits.Mercy;
                case "generosity": return DefaultTraits.Generosity;
                case "calculating": return DefaultTraits.Calculating;
                default: return null;
            }
        }

        internal static void ApplyArchetypeTraits(Hero hero, HeroGeneralArchetype archetype)
        {
            if (hero == null || archetype?.Traits == null)
            {
                return;
            }

            foreach (var entry in archetype.Traits)
            {
                var trait = FindTrait(entry.Key);
                if (trait == null)
                {
                    continue;
                }

                try
                {
                    hero.SetTraitLevel(trait, entry.Value);
                }
                catch
                {
                }
            }
        }

        private static bool Fail(string source, string reason, out string detail)
        {
            LastFailReason = reason;
            detail = reason;
            WriteReport(source, 0, 0, new List<PatrolSpawnResult>(), new List<string>(), reason);
            DebugLogger.Test($"[TBG CLAN PATROL] failed: {reason}", showInGame: false);
            InGameNotice.Fail(ModDisplay.CompactLine("TBG Clan Patrol", reason));
            ForgeStatus.SetTest(SpawnCommand, "FAIL", reason);
            return false;
        }

        private static void WriteReport(
            string source,
            int requestedCount,
            int troopsPerParty,
            List<PatrolSpawnResult> results,
            List<string> errors,
            string error)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.clan-patrol.result.v1\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"source\": \"{Escape(source)}\",");
                builder.AppendLine($"  \"requestedCount\": {requestedCount},");
                builder.AppendLine($"  \"spawnedCount\": {results.Count},");
                builder.AppendLine($"  \"troopsPerParty\": {troopsPerParty},");
                builder.AppendLine($"  \"patrolCount\": {_assignments.Count},");
                builder.AppendLine($"  \"passed\": {(error == null ? "true" : "false")},");
                builder.AppendLine($"  \"error\": {(error == null ? "null" : "\"" + Escape(error) + "\"")},");
                builder.AppendLine("  \"patrols\": [");
                for (var i = 0; i < results.Count; i++)
                {
                    var item = results[i];
                    builder.AppendLine("    {");
                    builder.AppendLine($"      \"heroId\": \"{Escape(item.HeroId)}\",");
                    builder.AppendLine($"      \"heroName\": \"{Escape(item.HeroName)}\",");
                    builder.AppendLine($"      \"templateId\": \"{Escape(item.TemplateId)}\",");
                    builder.AppendLine($"      \"partyId\": \"{Escape(item.PartyId)}\",");
                    builder.AppendLine($"      \"partyName\": \"{Escape(item.PartyName)}\",");
                    builder.AppendLine($"      \"fiefId\": \"{Escape(item.FiefId)}\",");
                    builder.AppendLine($"      \"fiefName\": \"{Escape(item.FiefName)}\",");
                    builder.AppendLine($"      \"troopsAdded\": {item.TroopsAdded},");
                    builder.AppendLine($"      \"armorApplied\": {(item.ArmorApplied ? "true" : "false")}");
                    builder.AppendLine(i < results.Count - 1 ? "    }," : "    }");
                }

                builder.AppendLine("  ],");
                builder.AppendLine("  \"errors\": [" + string.Join(", ", errors.Select(e => "\"" + Escape(e) + "\"")) + "]");
                builder.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, ReportFileName), builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG CLAN PATROL] could not write {ReportFileName}: {ex.Message}", showInGame: false);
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

        private static string SafePartyName(MobileParty party)
        {
            try
            {
                return party?.Name?.ToString() ?? "party";
            }
            catch
            {
                return "party";
            }
        }

        private static string SafeSettlementName(Settlement settlement)
        {
            try
            {
                return settlement?.Name?.ToString() ?? "fief";
            }
            catch
            {
                return "fief";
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

        private sealed class PatrolSpawnResult
        {
            public string HeroId;
            public string HeroName;
            public string TemplateId;
            public string PartyId;
            public string PartyName;
            public string FiefId;
            public string FiefName;
            public int TroopsAdded;
            public bool ArmorApplied;
        }
    }
}
