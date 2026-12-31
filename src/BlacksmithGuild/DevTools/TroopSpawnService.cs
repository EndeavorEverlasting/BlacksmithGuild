using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Roster;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Deterministic native console command for troop spawns (Strangler replacement for
    /// remembering internal troop ids and raw campaign console syntax):
    /// tbg.spawn_troops &lt;troop&gt; &lt;count&gt;
    /// Accepts exact troop ids, friendly aliases, or display names. Soldier/Gangster troops
    /// use campaign.add_troops; bandit occupation uses campaign.add_prisoner (prisoner roster).
    /// </summary>
    public static class TroopSpawnService
    {
        public const string SpawnTroopsConsoleCommand = "tbg.spawn_troops";
        public const string ResultFileName = "BlacksmithGuild_TroopSpawn.json";
        public const int MinCount = 1;
        public const int MaxCount = 10000;

        private static string _lastFailReason;

        public static string LastFailReason => _lastFailReason;
        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);

        private const string Usage =
            "Usage: tbg.spawn_troops <troop> <count> (count 1..10000). " +
            "Examples: tbg.spawn_troops khans guard 500; tbg.spawn_troops khuzait_khans_guard 500; " +
            "tbg.spawn_troops looters 20 (bandits go to the prisoner roster). " +
            "Aliases: looters, battanian archers, khuzait best troops, khans guard.";

        private static readonly Dictionary<string, string> Aliases =
            new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
            {
                { "looter", "looter" },
                { "looters", "looter" },
                { "banditlooter", "looter" },
                { "banditlooters", "looter" },
                { "battanianarcher", "battanian_fian_champion" },
                { "battanianarchers", "battanian_fian_champion" },
                { "britannianarcher", "battanian_fian_champion" },
                { "britannianarchers", "battanian_fian_champion" },
                { "britisharcher", "battanian_fian_champion" },
                { "britisharchers", "battanian_fian_champion" },
                { "battanianbestarcher", "battanian_fian_champion" },
                { "battanianbestarchers", "battanian_fian_champion" },
                { "battanianelitearcher", "battanian_fian_champion" },
                { "battanianelitearchers", "battanian_fian_champion" },
                { "fianchampion", "battanian_fian_champion" },
                { "khuzaitbest", "khuzait_khans_guard" },
                { "khuzaitbesttroop", "khuzait_khans_guard" },
                { "khuzaitbesttroops", "khuzait_khans_guard" },
                { "khuzaitelite", "khuzait_khans_guard" },
                { "khuzaitelitetroops", "khuzait_khans_guard" },
                { "khansguard", "khuzait_khans_guard" },
                { "khuzaitkhansguard", "khuzait_khans_guard" }
            };

        [CommandLineFunctionality.CommandLineArgumentFunction("spawn_troops", "tbg")]
        public static string SpawnTroopsNativeConsoleCommand(List<string> arguments)
        {
            return TryRunFromArguments(arguments, "console." + SpawnTroopsConsoleCommand, out var detail)
                ? detail
                : "Troop spawn failed: " + detail;
        }

        public static bool TryRunFromArguments(List<string> arguments, string source, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? SpawnTroopsConsoleCommand : source;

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

            if (values.Count < 2)
            {
                return Fail(effectiveSource, null, "Missing troop or count. " + Usage, out detail);
            }

            if (!int.TryParse(values[values.Count - 1], NumberStyles.Integer, CultureInfo.InvariantCulture, out var count)
                || count < MinCount || count > MaxCount)
            {
                return Fail(
                    effectiveSource,
                    null,
                    $"Invalid count '{values[values.Count - 1]}'. Count must be {MinCount}..{MaxCount}. " + Usage,
                    out detail);
            }

            var query = string.Join(" ", values.GetRange(0, values.Count - 1));
            return TrySpawnTroops(query, count, effectiveSource, out detail);
        }

        public static bool TrySpawnTroops(string query, int count, string source, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? SpawnTroopsConsoleCommand : source;
            var plan = new SpawnPlan { Query = query ?? string.Empty, Count = count };

            if (string.IsNullOrWhiteSpace(query))
            {
                return Fail(effectiveSource, plan, "Troop name is empty. " + Usage, out detail);
            }

            if (count < MinCount || count > MaxCount)
            {
                return Fail(
                    effectiveSource,
                    plan,
                    $"Count must be {MinCount}..{MaxCount} (got {count}). " + Usage,
                    out detail);
            }

            try
            {
                if (Campaign.Current == null || Hero.MainHero == null || MobileParty.MainParty == null)
                {
                    return Fail(effectiveSource, plan, "campaign is not ready; load a save first.", out detail);
                }

                var party = MobileParty.MainParty;
                if (party.MemberRoster == null || party.PrisonRoster == null)
                {
                    return Fail(effectiveSource, plan, "main party roster is unavailable.", out detail);
                }

                if (!TryResolveTroop(query, out var character, out var resolveError))
                {
                    return Fail(effectiveSource, plan, resolveError, out detail);
                }

                plan.TroopId = character.StringId;
                plan.TroopName = SafeName(character);
                plan.Occupation = SafeOccupation(character);
                plan.Bandit = IsBanditOccupation(character);
                var roster = plan.Bandit ? party.PrisonRoster : party.MemberRoster;
                plan.RosterBefore = roster.GetTroopCount(character);
                plan.Destination = plan.Bandit ? "prisoner" : "party";

                var commandName = plan.Bandit ? "campaign.add_prisoner" : "campaign.add_troops";
                var commandArguments = new List<string>
                {
                    character.StringId,
                    "|",
                    count.ToString(CultureInfo.InvariantCulture)
                };

                var found = false;
                try
                {
                    CommandLineFunctionality.CallFunction(commandName, commandArguments, out found);
                }
                catch (Exception ex)
                {
                    return Fail(effectiveSource, plan, $"native command '{commandName}' failed: {ex.Message}", out detail);
                }

                if (!found)
                {
                    return Fail(
                        effectiveSource,
                        plan,
                        $"native command '{commandName}' was not found in the running game.",
                        out detail);
                }

                plan.RosterAfter = roster.GetTroopCount(character);
                var expected = plan.RosterBefore + count;
                if (plan.RosterAfter != expected)
                {
                    return Fail(
                        effectiveSource,
                        plan,
                        $"roster total mismatch for {plan.TroopName} ({plan.TroopId}): before={plan.RosterBefore}, after={plan.RosterAfter}, expected={expected}.",
                        out detail);
                }

                detail =
                    $"Spawned {count} {plan.TroopName} ({plan.TroopId}) into the {plan.Destination} roster: " +
                    $"{plan.RosterBefore} -> {plan.RosterAfter}.";
                plan.Status = "Ok";
                plan.Detail = detail;
                WriteResult(plan, effectiveSource);
                var receipt = new List<string>
                {
                    $"{plan.TroopName} ({plan.TroopId}): +{count} into {plan.Destination} roster ({plan.RosterBefore} -> {plan.RosterAfter})"
                };
                if (plan.Bandit)
                {
                    receipt.Add("Bandit occupation: recruit this prisoner in the Party screen to turn it into a troop.");
                }

                DebugLogger.Test($"[TBG SPAWN] {SpawnTroopsConsoleCommand} status=Ok {detail}", showInGame: false);
                ForgeStatus.SetTest(SpawnTroopsConsoleCommand, "PASS", detail);
                NativeConsoleReceipt.EmitCert("SPAWN TROOPS", SpawnTroopsConsoleCommand, receipt, passed: true);
                InGameNotice.Success(ModDisplay.CompactLine("Spawn Troops", $"+{count} {plan.TroopName} ({plan.RosterBefore}->{plan.RosterAfter})"));
                InGameNotice.Info(ModDisplay.CompactLine("Spawn Troops", $"json={ResultFileName}"));
                return true;
            }
            catch (Exception ex)
            {
                return Fail(effectiveSource, plan, ex.Message, out detail);
            }
        }

        public static bool TryResolveTroop(string query, out CharacterObject character, out string error)
        {
            character = null;
            error = null;
            var trimmed = (query ?? string.Empty).Trim();
            if (string.IsNullOrWhiteSpace(trimmed))
            {
                error = "Troop name is empty. " + Usage;
                return false;
            }

            var candidates = new List<CharacterObject>();
            try
            {
                foreach (var candidate in CharacterObject.All)
                {
                    if (candidate == null || candidate.IsHero || string.IsNullOrWhiteSpace(candidate.StringId))
                    {
                        continue;
                    }

                    if (candidate.StringId.StartsWith("tournament_template_", StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }

                    candidates.Add(candidate);
                }
            }
            catch (Exception ex)
            {
                error = $"could not read the installed troop catalog: {ex.Message}";
                return false;
            }

            if (candidates.Count == 0)
            {
                error = "no troop catalog entries are available in the running game.";
                return false;
            }

            foreach (var candidate in candidates)
            {
                if (string.Equals(candidate.StringId, trimmed, StringComparison.OrdinalIgnoreCase))
                {
                    character = candidate;
                    return true;
                }
            }

            var key = Normalize(trimmed);
            if (string.IsNullOrWhiteSpace(key))
            {
                error = $"Troop name '{query}' has no letters or digits.";
                return false;
            }

            if (Aliases.TryGetValue(key, out var aliasId))
            {
                foreach (var candidate in candidates)
                {
                    if (string.Equals(candidate.StringId, aliasId, StringComparison.OrdinalIgnoreCase))
                    {
                        character = candidate;
                        return true;
                    }
                }

                error = $"Alias '{trimmed}' points to '{aliasId}', but that troop is not present in the installed catalog.";
                return false;
            }

            var named = new List<CharacterObject>();
            foreach (var candidate in candidates)
            {
                if (Normalize(candidate.StringId) == key || Normalize(SafeName(candidate)) == key)
                {
                    named.Add(candidate);
                }
            }

            if (named.Count == 1)
            {
                character = named[0];
                return true;
            }

            if (named.Count > 1)
            {
                error = $"Ambiguous troop '{trimmed}'; matches: {DescribeMatches(named)}. Use an exact troop id.";
                return false;
            }

            var partial = new List<CharacterObject>();
            foreach (var candidate in candidates)
            {
                if (Normalize(candidate.StringId).Contains(key) || Normalize(SafeName(candidate)).Contains(key))
                {
                    partial.Add(candidate);
                }
            }

            if (partial.Count == 1)
            {
                character = partial[0];
                return true;
            }

            if (partial.Count > 1)
            {
                error = $"Ambiguous troop '{trimmed}'; matches include: {DescribeMatches(partial)}. Use an exact troop id.";
                return false;
            }

            error = $"Unknown troop '{trimmed}'. Use an exact troop id or one of: looters, battanian archers, khuzait best troops, khans guard.";
            return false;
        }

        private static string DescribeMatches(List<CharacterObject> matches)
        {
            var ids = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (var i = 0; i < matches.Count && ids.Count < 12; i++)
            {
                var id = matches[i]?.StringId ?? string.Empty;
                if (!string.IsNullOrWhiteSpace(id) && seen.Add(id))
                {
                    ids.Add(id);
                }
            }

            ids.Sort(StringComparer.OrdinalIgnoreCase);
            return string.Join(", ", ids);
        }

        public static bool IsBanditOccupation(CharacterObject character)
        {
            try
            {
                if (character.Occupation == Occupation.Bandit)
                {
                    return true;
                }

                var culture = character.Culture?.StringId ?? string.Empty;
                if (culture.IndexOf("bandit", StringComparison.OrdinalIgnoreCase) >= 0
                    || culture.IndexOf("looter", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    return true;
                }
            }
            catch
            {
            }

            return string.Equals(character.StringId, "looter", StringComparison.OrdinalIgnoreCase);
        }

        private static string SafeOccupation(CharacterObject character)
        {
            try
            {
                return character?.Occupation.ToString() ?? "Unknown";
            }
            catch
            {
                return "Unknown";
            }
        }

        private static string SafeName(CharacterObject character)
        {
            try
            {
                var name = character?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? character?.StringId ?? "(unknown)" : name;
            }
            catch
            {
                return character?.StringId ?? "(unknown)";
            }
        }

        private static string Normalize(string value)
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                return string.Empty;
            }

            var builder = new StringBuilder();
            foreach (var ch in value)
            {
                if (char.IsLetterOrDigit(ch))
                {
                    builder.Append(char.ToLowerInvariant(ch));
                }
            }

            return builder.ToString();
        }

        private static bool Fail(string source, SpawnPlan plan, string failure, out string detail)
        {
            detail = failure;
            _lastFailReason = failure;
            var result = plan ?? new SpawnPlan();
            result.Status = "Failed";
            result.Detail = failure;
            WriteResult(result, source);
            DebugLogger.Test($"[TBG SPAWN] {SpawnTroopsConsoleCommand} failed: {failure}", showInGame: false);
            ForgeStatus.SetTest(SpawnTroopsConsoleCommand, "FAIL", failure);
            InGameNotice.Fail(ModDisplay.CompactLine("Spawn Troops", failure));
            return false;
        }

        private static void WriteResult(SpawnPlan plan, string source)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.troop-spawn/v1\",");
                builder.AppendLine($"  \"status\": \"{Escape(plan.Status ?? string.Empty)}\",");
                builder.AppendLine($"  \"detail\": \"{Escape(plan.Detail ?? string.Empty)}\",");
                builder.AppendLine($"  \"source\": \"{Escape(source ?? string.Empty)}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"query\": \"{Escape(plan.Query ?? string.Empty)}\",");
                builder.AppendLine($"  \"troopId\": {FormatNullable(plan.TroopId)},");
                builder.AppendLine($"  \"troopName\": {FormatNullable(plan.TroopName)},");
                builder.AppendLine($"  \"occupation\": {FormatNullable(plan.Occupation)},");
                builder.AppendLine($"  \"bandit\": {(plan.Bandit ? "true" : "false")},");
                builder.AppendLine($"  \"count\": {plan.Count},");
                builder.AppendLine($"  \"destination\": {FormatNullable(plan.Destination)},");
                builder.AppendLine($"  \"rosterBefore\": {plan.RosterBefore},");
                builder.AppendLine($"  \"rosterAfter\": {plan.RosterAfter},");
                builder.AppendLine($"  \"expectedRosterAfter\": {plan.RosterBefore + plan.Count}");
                builder.AppendLine("}");
                File.WriteAllText(ResultPath, builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG SPAWN] Failed to write result JSON: {ex.Message}", showInGame: false);
            }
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

        private sealed class SpawnPlan
        {
            public string Query;
            public string TroopId;
            public string TroopName;
            public string Occupation;
            public bool Bandit;
            public int Count;
            public string Destination;
            public int RosterBefore;
            public int RosterAfter;
            public string Status;
            public string Detail;
        }
    }
}
