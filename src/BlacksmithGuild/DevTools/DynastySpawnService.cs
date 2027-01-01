using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Spawns a hero from an existing hero template and brings it into the player clan (dynasty).
    /// A full wanderer name such as "Narmys the Surgeon" keeps that name on the new hero.
    /// The new hero receives the main hero armor through HeroArmorConfigurationService.
    /// Entry points:
    ///   native console: tbg.spawn_dynasty_hero &lt;templateId|wandererName&gt; [age]
    ///   inbox command: SpawnDynastyHero
    ///   map-ready hook: applies a pending hero-name fix
    /// </summary>
    public static class DynastySpawnService
    {
        public const string SpawnCommand = "SpawnDynastyHero";
        public const string ConsoleSpawnCommand = "tbg.spawn_dynasty_hero";
        public const string ReportFileName = "BlacksmithGuild_DynastySpawn.json";
        public const string RequestFileName = "BlacksmithGuild_DynastySpawnRequest.json";
        public const string RenameRequestFileName = "BlacksmithGuild_DynastySpawnRename.json";
        public const string RenameResultFileName = "BlacksmithGuild_DynastySpawnRenameResult.json";

        private const string Usage =
            "Usage: tbg.spawn_dynasty_hero <templateId|wandererName> [age]. " +
            "A full wanderer name keeps its name on the new hero. " +
            "Example: tbg.spawn_dynasty_hero spc_wanderer_empire_10 20; tbg.spawn_dynasty_hero \"Narmys the Surgeon\".";

        public static string LastFailReason { get; private set; }
        public static string LastSummary { get; private set; }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleSpawnCommand, StringComparison.OrdinalIgnoreCase);
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("spawn_dynasty_hero", "tbg")]
        public static string SpawnDynastyHeroNativeConsoleCommand(List<string> arguments)
        {
            return TrySpawnFromArguments(arguments, "console." + ConsoleSpawnCommand, out var detail)
                ? detail
                : $"Dynasty spawn failed: {detail}";
        }

        /// <summary>Inbox command entry. Reads templateId and age from an optional request file.</summary>
        public static bool TryRunInboxCommand(string source, out string detail)
        {
            var arguments = new List<string>();
            try
            {
                var requestPath = Path.Combine(BasePath.Name, RequestFileName);
                if (File.Exists(requestPath))
                {
                    var raw = File.ReadAllText(requestPath);
                    var templateMatch = System.Text.RegularExpressions.Regex.Match(raw, "\"templateId\"\\s*:\\s*\"([^\"]+)\"", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                    if (templateMatch.Success)
                    {
                        arguments.Add(templateMatch.Groups[1].Value.Trim());
                    }

                    var ageMatch = System.Text.RegularExpressions.Regex.Match(raw, "\"age\"\\s*:\\s*(\\d+)", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                    if (ageMatch.Success)
                    {
                        arguments.Add(ageMatch.Groups[1].Value.Trim());
                    }
                }
            }
            catch
            {
            }

            if (arguments.Count == 0)
            {
                arguments.Add("spc_wanderer_empire_0");
            }

            return TrySpawnFromArguments(arguments, string.IsNullOrWhiteSpace(source) ? SpawnCommand : source, out detail);
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = $"TBG backend command '{name}' is not recognized.";
                return false;
            }

            return TrySpawnFromArguments(arguments, string.IsNullOrWhiteSpace(source) ? "console." + name : source, out detail);
        }

        public static bool TrySpawnFromArguments(List<string> arguments, string source, out string detail)
        {
            LastFailReason = null;
            LastSummary = null;
            detail = null;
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

            if (values.Count == 0)
            {
                return Fail(source, "Missing template id or wanderer name. " + Usage, out detail);
            }

            var age = HeroArmorConfigurationRegistry.SpawnDefaultAge;
            if (values.Count > 1)
            {
                var last = values[values.Count - 1];
                if (int.TryParse(last, NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsedAge))
                {
                    if (parsedAge < HeroArmorConfigurationRegistry.SpawnMinAge || parsedAge > HeroArmorConfigurationRegistry.SpawnMaxAge)
                    {
                        return Fail(
                            source,
                            $"Age must be {HeroArmorConfigurationRegistry.SpawnMinAge}..{HeroArmorConfigurationRegistry.SpawnMaxAge} (got {parsedAge}).",
                            out detail);
                    }

                    age = parsedAge;
                    values.RemoveAt(values.Count - 1);
                }
            }

            var query = string.Join(" ", values);
            var mainHero = Hero.MainHero;
            var playerClan = Clan.PlayerClan ?? mainHero?.Clan;
            if (Campaign.Current == null || mainHero == null || playerClan == null)
            {
                return Fail(source, "campaign or player clan is not ready; load a save first.", out detail);
            }

            if (!GameSessionState.IsCampaignMapReady)
            {
                return Fail(source, "campaign map not ready.", out detail);
            }

            var templateId = ResolveTemplateId(query);
            if (string.IsNullOrWhiteSpace(templateId))
            {
                return Fail(source, $"Unknown template or wanderer '{query}'. Use a spc_wanderer_* id or a wanderer name.", out detail);
            }

            var requestedName = ResolveRequestedHeroName(query, templateId);
            if (!string.IsNullOrWhiteSpace(requestedName)
                && !HeroNamingService.ValidateName(requestedName, out _, out var nameValidationError))
            {
                return Fail(source, $"Requested hero name is invalid: {nameValidationError}", out detail);
            }

            var template = CharacterObject.Find(templateId);
            if (template == null)
            {
                return Fail(source, $"Hero template '{templateId}' is not present in the running game.", out detail);
            }

            try
            {
                Settlement bornSettlement = mainHero.CurrentSettlement ?? mainHero.HomeSettlement;
                if (bornSettlement == null && Settlement.All != null && Settlement.All.Count > 0)
                {
                    bornSettlement = Settlement.All[0];
                }
                var hero = HeroCreator.CreateSpecialHero(template, bornSettlement, playerClan, null, age);
                if (hero == null)
                {
                    return Fail(source, $"HeroCreator.CreateSpecialHero returned no hero for '{templateId}'.", out detail);
                }

                var nameApplied = true;
                if (!string.IsNullOrWhiteSpace(requestedName))
                {
                    nameApplied = HeroNamingService.ApplyToHero(hero, requestedName, out var nameError);
                    if (!nameApplied)
                    {
                        DebugLogger.Test($"[TBG DYNASTY] could not apply requested name '{requestedName}': {nameError}", showInGame: false);
                    }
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

                var joinedClan = ReferenceEquals(hero.Clan, playerClan);
                var joinedParty = false;
                if (age >= HeroArmorConfigurationRegistry.SpawnPartyMinimumAge && MobileParty.MainParty != null)
                {
                    try
                    {
                        AddHeroToPartyAction.Apply(hero, MobileParty.MainParty, false);
                        joinedParty = ReferenceEquals(hero.PartyBelongedTo, MobileParty.MainParty);
                    }
                    catch
                    {
                    }
                }

                var armor = HeroArmorConfigurationService.ApplyToHero(hero, source, recordProcessed: true);
                var armorApplied = armor != null && armor.Errors.Count == 0;
                var name = hero.Name?.ToString() ?? hero.StringId ?? "hero";
                LastSummary =
                    $"spawned {name} from {templateId} (age {age}) into clan {playerClan.Name}; inClan={joinedClan}, inParty={joinedParty}, armorApplied={armorApplied}, nameApplied={nameApplied}.";
                WriteReport(source, templateId, hero, age, joinedClan, joinedParty, armor, requestedName, nameApplied);
                DebugLogger.Test($"[TBG DYNASTY] {LastSummary}", showInGame: false);
                if (!joinedClan)
                {
                    return Fail(source, $"{LastSummary} The hero did not join the player clan; see {ReportFileName}.", out detail);
                }

                InGameNotice.Success(ModDisplay.CompactLine("TBG Dynasty", LastSummary));
                detail = LastSummary;
                return true;
            }
            catch (Exception ex)
            {
                return Fail(source, $"spawn failed: {ex.Message}", out detail);
            }
        }

        private static string ResolveTemplateId(string query)
        {
            HeroGeneralArchetype archetype;
            if (HeroGeneralConfigurationRegistry.TryGetArchetype(query, out archetype))
            {
                return archetype.TemplateId;
            }

            if (HeroGeneralConfigurationRegistry.TryMatchArchetypeByName(query, null, out archetype))
            {
                return archetype.TemplateId;
            }

            var direct = CharacterObject.Find(query);
            return direct != null ? direct.StringId : null;
        }

        /// <summary>Returns the requested full hero name when the query is a wanderer name with a first name, not a template id or bare archetype.</summary>
        private static string ResolveRequestedHeroName(string query, string templateId)
        {
            var trimmed = (query ?? string.Empty).Trim();
            if (trimmed.Length == 0 || string.Equals(trimmed, templateId, StringComparison.OrdinalIgnoreCase))
            {
                return null;
            }

            HeroGeneralArchetype archetype;
            if (HeroGeneralConfigurationRegistry.TryGetArchetype(trimmed, out archetype))
            {
                return null;
            }

            if (!HeroGeneralConfigurationRegistry.TryMatchArchetypeByName(trimmed, null, out archetype)
                || string.Equals(trimmed, archetype.Name, StringComparison.OrdinalIgnoreCase)
                || !trimmed.EndsWith(" " + archetype.Name, StringComparison.OrdinalIgnoreCase))
            {
                return null;
            }

            var firstName = trimmed.Substring(0, trimmed.Length - archetype.Name.Length - 1).Trim();
            return firstName.Length > 0 ? trimmed : null;
        }

        /// <summary>Map-ready hook: applies a pending spawn-name fix such as Losys to Narmys the Surgeon.</summary>
        public static void OnCampaignMapReady()
        {
            try
            {
                if (Campaign.Current == null || !GameSessionState.IsCampaignMapReady)
                {
                    return;
                }

                var requestPath = Path.Combine(BasePath.Name, RenameRequestFileName);
                if (!File.Exists(requestPath))
                {
                    return;
                }

                var raw = File.ReadAllText(requestPath);
                var heroId = ReadJsonString(raw, "heroId");
                var requestedName = ReadJsonString(raw, "name");
                if (string.IsNullOrWhiteSpace(heroId) || string.IsNullOrWhiteSpace(requestedName))
                {
                    return;
                }

                if (!HeroNamingService.ValidateName(requestedName, out var normalized, out var validationError))
                {
                    WriteRenameResult(requestPath, heroId, null, requestedName, "Failed", "invalid name: " + validationError);
                    return;
                }

                Hero target = null;
                if (Hero.AllAliveHeroes != null)
                {
                    foreach (var hero in Hero.AllAliveHeroes)
                    {
                        if (hero != null && string.Equals(hero.StringId, heroId.Trim(), StringComparison.OrdinalIgnoreCase))
                        {
                            target = hero;
                            break;
                        }
                    }
                }

                if (target == null)
                {
                    WriteRenameResult(requestPath, heroId, null, requestedName, "Failed", "hero not found");
                    return;
                }

                var before = target.Name?.ToString() ?? string.Empty;
                if (string.Equals(before, normalized, StringComparison.Ordinal))
                {
                    WriteRenameResult(requestPath, heroId, before, normalized, "Ok", null);
                    return;
                }

                var applied = HeroNamingService.ApplyToHero(target, normalized, out var error);
                WriteRenameResult(requestPath, heroId, before, normalized, applied ? "Ok" : "Failed", error);
                if (applied)
                {
                    LastSummary = $"renamed dynasty hero {before} to {normalized}.";
                    DebugLogger.Test($"[TBG DYNASTY] {LastSummary}", showInGame: false);
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG DYNASTY] pending name fix failed: {ex.Message}", showInGame: false);
            }
        }

        private static string ReadJsonString(string raw, string key)
        {
            var match = Regex.Match(raw ?? string.Empty, "\"" + key + "\"\\s*:\\s*\"([^\"]*)\"", RegexOptions.IgnoreCase);
            return match.Success ? match.Groups[1].Value.Trim() : null;
        }

        private static void WriteRenameResult(string requestPath, string heroId, string before, string after, string status, string error)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.dynasty-spawn.rename-result.v1\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"heroId\": \"{Escape(heroId)}\",");
                builder.AppendLine($"  \"before\": \"{Escape(before ?? string.Empty)}\",");
                builder.AppendLine($"  \"after\": \"{Escape(after ?? string.Empty)}\",");
                builder.AppendLine($"  \"status\": \"{Escape(status)}\",");
                builder.AppendLine($"  \"error\": {(string.IsNullOrEmpty(error) ? "null" : "\"" + Escape(error) + "\"")}");
                builder.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, RenameResultFileName), builder.ToString(), new UTF8Encoding(false));
                if (File.Exists(requestPath))
                {
                    File.Delete(requestPath);
                }
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG DYNASTY] could not write {RenameResultFileName}: {ex.Message}", showInGame: false);
            }
        }

        private static bool Fail(string source, string reason, out string detail)
        {
            LastFailReason = reason;
            detail = reason;
            WriteReport(source, null, null, 0, false, false, null);
            DebugLogger.Test($"[TBG DYNASTY] failed: {reason}", showInGame: false);
            InGameNotice.Fail(ModDisplay.CompactLine("TBG Dynasty", reason));
            return false;
        }

        private static void WriteReport(
            string source,
            string templateId,
            Hero hero,
            int age,
            bool joinedClan,
            bool joinedParty,
            HeroArmorTargetResult armor,
            string requestedName = null,
            bool nameApplied = true)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.dynasty-spawn.result.v1\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine($"  \"source\": \"{Escape(source)}\",");
                builder.AppendLine($"  \"templateId\": \"{Escape(templateId ?? string.Empty)}\",");
                builder.AppendLine($"  \"heroName\": \"{Escape(hero?.Name?.ToString() ?? string.Empty)}\",");
                builder.AppendLine($"  \"heroId\": \"{Escape(hero?.StringId ?? string.Empty)}\",");
                builder.AppendLine($"  \"requestedName\": \"{Escape(requestedName ?? string.Empty)}\",");
                builder.AppendLine($"  \"nameApplied\": {(nameApplied ? "true" : "false")},");
                builder.AppendLine($"  \"age\": {age},");
                builder.AppendLine($"  \"joinedClan\": {(joinedClan ? "true" : "false")},");
                builder.AppendLine($"  \"joinedParty\": {(joinedParty ? "true" : "false")},");
                builder.AppendLine($"  \"armorApplied\": {(armor != null && armor.Errors.Count == 0 ? "true" : "false")},");
                builder.AppendLine($"  \"armorSlotsWritten\": {(armor != null ? armor.SlotsApplied : 0)},");
                builder.AppendLine($"  \"weaponsSkipped\": {(armor != null ? armor.WeaponsSkipped.Count : 0)},");
                builder.AppendLine($"  \"detail\": \"{Escape(LastSummary ?? LastFailReason ?? string.Empty)}\"");
                builder.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, ReportFileName), builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG DYNASTY] could not write {ReportFileName}: {ex.Message}", showInGame: false);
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
    }
}
