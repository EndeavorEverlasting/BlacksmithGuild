using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.TavernHeroes;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    public sealed class HeroGeneralConfigurationHeroResult
    {
        public string HeroName { get; set; }
        public bool IsMainHero { get; set; }
        public string Kind { get; set; }
        public string TraitSource { get; set; }
        public string ArchetypeId { get; set; }
        public string ArchetypeName { get; set; }
        public string Source { get; set; }
        public List<string> Errors { get; } = new List<string>();
        public List<string> Warnings { get; } = new List<string>();
    }

    /// <summary>
    /// Generates and applies the general hero configuration from
    /// .tbg/harness/policies/hero-general-configuration.policy.json (runtime mirror in
    /// HeroGeneralConfigurationRegistry). It builds hero configurations without the game's
    /// character-creation mechanics and can apply them to the main hero and companion heroes.
    /// </summary>
    public static class HeroGeneralConfigurationService
    {
        public const string GenerateCommand = "GenerateHeroGeneralConfigurations";
        public const string ApplyCommand = "ApplyHeroGeneralConfiguration";
        public const string GenerateReportFileName = "BlacksmithGuild_HeroGeneralConfiguration.json";
        public const string ApplyReportFileName = "BlacksmithGuild_HeroGeneralConfigurationApply.json";

        public static string LastFailReason { get; private set; }

        public static DevCommandResult GenerateAll()
        {
            LastFailReason = null;
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine($"  \"schema\": \"{HeroGeneralConfigurationRegistry.Schema}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine("  \"source\": \"HeroGeneralConfigurationService.GenerateAll\",");
                var archetypes = HeroGeneralConfigurationRegistry.GetAllArchetypes();
                builder.AppendLine($"  \"archetypeCount\": {archetypes.Count},");
                AppendConfiguration(builder, "hero", HeroGeneralConfigurationRegistry.GenerateHero(), 2, trailingComma: true);
                AppendConfiguration(builder, "suitor", HeroGeneralConfigurationRegistry.GenerateSuitor(), 2, trailingComma: true);
                AppendDoctrineSelections(builder, 2, trailingComma: true);
                AppendBands(builder, 2, trailingComma: true);
                builder.AppendLine("  \"wanderers\": [");
                for (var index = 0; index < archetypes.Count; index++)
                {
                    var config = HeroGeneralConfigurationRegistry.GenerateWanderer(archetypes[index].TemplateId);
                    AppendConfiguration(builder, null, config, 4, trailingComma: index < archetypes.Count - 1);
                }

                builder.AppendLine("  ],");
                builder.AppendLine("  \"companions\": [");
                for (var index = 0; index < archetypes.Count; index++)
                {
                    var config = HeroGeneralConfigurationRegistry.GenerateCompanion(archetypes[index].TemplateId);
                    AppendConfiguration(builder, null, config, 4, trailingComma: index < archetypes.Count - 1);
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(Path.Combine(BasePath.Name, GenerateReportFileName), builder.ToString(), new UTF8Encoding(false));
                DebugLogger.Test(
                    $"[TBG HEROCONFIG] generated {archetypes.Count} archetypes -> {GenerateReportFileName}",
                    showInGame: false);
                InGameNotice.Info($"TBG HEROCONFIG: generated {archetypes.Count} hero archetypes.");
                return DevCommandResult.Success;
            }
            catch (Exception ex)
            {
                return Fail($"generate failed: {ex.Message}");
            }
        }

        public static DevCommandResult TryApplyFromCommand()
        {
            LastFailReason = null;
            var mainHero = Hero.MainHero;
            if (mainHero == null || mainHero.HeroDeveloper == null)
            {
                return Fail("campaign is not ready; load a save first.");
            }

            if (!GameSessionState.IsCampaignMapReady)
            {
                return Fail("campaign map not ready.");
            }

            try
            {
                var targets = HeroProgressionDevTools.GetPartyProgressionTargets();
                if (targets == null || targets.Count == 0)
                {
                    return Fail("no eligible heroes were found.");
                }

                var results = new List<HeroGeneralConfigurationHeroResult>();
                foreach (var hero in targets)
                {
                    if (hero == null || hero.HeroDeveloper == null)
                    {
                        continue;
                    }

                    var config = ResolveConfigurationForHero(hero);
                    var result = new HeroGeneralConfigurationHeroResult
                    {
                        HeroName = hero == mainHero ? "main hero" : SafeHeroLabel(hero),
                        IsMainHero = hero == mainHero,
                        Kind = config.Kind.ToString(),
                        TraitSource = config.TraitSource,
                        ArchetypeId = config.ArchetypeId,
                        ArchetypeName = config.DisplayName,
                        Source = config.Source
                    };

                    ApplyConfiguration(hero, config, result);
                    results.Add(result);
                }

                WriteApplyReport(results);
                var errorCount = results.Sum(entry => entry.Errors.Count);
                var warningCount = results.Sum(entry => entry.Warnings.Count);
                DebugLogger.Test(
                    $"[TBG HEROCONFIG] applied general configuration to {results.Count} hero(es); errors={errorCount} warnings={warningCount}",
                    showInGame: false);
                if (errorCount > 0)
                {
                    return Fail($"applied with {errorCount} error(s); see {ApplyReportFileName}.");
                }

                InGameNotice.Info($"TBG HEROCONFIG: general hero configuration applied to {results.Count} hero(es).");
                return DevCommandResult.Success;
            }
            catch (Exception ex)
            {
                return Fail($"apply failed: {ex.Message}");
            }
        }

        public static HeroGeneralConfiguration ResolveConfigurationForHero(Hero hero)
        {
            if (hero == null)
            {
                return HeroGeneralConfigurationRegistry.GenerateGeneral();
            }

            if (hero == Hero.MainHero)
            {
                return HeroGeneralConfigurationRegistry.GenerateHero();
            }

            HeroGeneralArchetype archetype;
            var name = hero.Name != null ? hero.Name.ToString() : null;
            var culture = ResolveCultureId(hero);
            if (HeroGeneralConfigurationRegistry.TryMatchArchetypeByName(name, culture, out archetype))
            {
                return HeroGeneralConfigurationRegistry.GenerateCompanion(archetype.TemplateId);
            }

            return HeroGeneralConfigurationRegistry.GenerateCompanionForCulture(culture, TavernHeroDoctrine.GetDoctrineLabel());
        }

        private static string ResolveCultureId(Hero hero)
        {
            try
            {
                if (hero?.Culture == null)
                {
                    return null;
                }

                var stringId = hero.Culture.StringId;
                if (!string.IsNullOrWhiteSpace(stringId))
                {
                    return stringId;
                }

                return hero.Culture.Name != null ? hero.Culture.Name.ToString() : null;
            }
            catch
            {
                return null;
            }
        }

        private static void ApplyConfiguration(Hero hero, HeroGeneralConfiguration config, HeroGeneralConfigurationHeroResult result)
        {
            foreach (var entry in config.Attributes)
            {
                var attribute = FindAttribute(entry.Key);
                if (attribute == null)
                {
                    result.Errors.Add($"attribute.{entry.Key}: unknown attribute");
                    continue;
                }

                if (!HeroProgressionDevTools.EnsureAttribute(hero, attribute, entry.Value))
                {
                    result.Errors.Add($"attribute.{entry.Key}: failed to reach {entry.Value}");
                }
            }

            foreach (var entry in config.Focus)
            {
                var skill = HeroProgressionDevTools.FindSkill(entry.Key);
                if (skill == null)
                {
                    result.Errors.Add($"focus.{entry.Key}: unknown skill");
                    continue;
                }

                if (!HeroProgressionDevTools.EnsureFocus(hero, skill, entry.Value))
                {
                    result.Errors.Add($"focus.{entry.Key}: failed to reach {entry.Value}");
                }
            }

            if (config.TraitSource != "preserve")
            {
                foreach (var entry in config.Traits)
                {
                    var trait = FindTrait(entry.Key);
                    if (trait == null)
                    {
                        result.Errors.Add($"trait.{entry.Key}: unknown trait");
                        continue;
                    }

                    try
                    {
                        hero.SetTraitLevel(trait, entry.Value);
                        if (hero.GetTraitLevel(trait) != entry.Value)
                        {
                            result.Errors.Add($"trait.{entry.Key}: failed to reach {entry.Value}");
                        }
                    }
                    catch (Exception ex)
                    {
                        result.Errors.Add($"trait.{entry.Key}: {ex.Message}");
                    }
                }
            }

            foreach (var entry in config.SkillFloors)
            {
                var skill = HeroProgressionDevTools.FindSkill(entry.Key);
                if (skill == null)
                {
                    result.Errors.Add($"skill.{entry.Key}: unknown skill");
                    continue;
                }

                if (!HeroProgressionDevTools.EnsureSkillFloor(hero, skill, entry.Value))
                {
                    result.Errors.Add($"skill.{entry.Key}: failed to reach floor {entry.Value}");
                    continue;
                }

                var achieved = hero.GetSkillValue(skill);
                if (!HeroProgressionDevTools.EnsurePreferredPerks(
                        hero,
                        skill,
                        achieved,
                        HeroGeneralConfigurationRegistry.DefaultPerkArchetypeId))
                {
                    result.Warnings.Add($"perk preference conflict or unavailable for {skill.StringId} up to {achieved}");
                }
            }
        }

        private static TraitObject FindTrait(string key)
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

        private static CharacterAttribute FindAttribute(string key)
        {
            switch ((key ?? string.Empty).ToLowerInvariant())
            {
                case "vigor": return DefaultCharacterAttributes.Vigor;
                case "control": return DefaultCharacterAttributes.Control;
                case "endurance": return DefaultCharacterAttributes.Endurance;
                case "cunning": return DefaultCharacterAttributes.Cunning;
                case "social": return DefaultCharacterAttributes.Social;
                case "intelligence": return DefaultCharacterAttributes.Intelligence;
                default: return null;
            }
        }

        private static string SafeHeroLabel(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? "companion" : name;
            }
            catch
            {
                return "companion";
            }
        }

        private static DevCommandResult Fail(string reason)
        {
            LastFailReason = reason;
            DebugLogger.Test($"[TBG HEROCONFIG] failed: {reason}", showInGame: false);
            InGameNotice.Fail($"TBG HEROCONFIG: {reason}");
            return DevCommandResult.Failed;
        }

        private static void WriteApplyReport(List<HeroGeneralConfigurationHeroResult> results)
        {
            var builder = new StringBuilder();
            builder.AppendLine("{");
            builder.AppendLine($"  \"schema\": \"{HeroGeneralConfigurationRegistry.Schema}\",");
            builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
            builder.AppendLine("  \"source\": \"HeroGeneralConfigurationService.TryApplyFromCommand\",");
            builder.AppendLine($"  \"heroCount\": {results.Count},");
            builder.AppendLine("  \"heroes\": [");
            for (var index = 0; index < results.Count; index++)
            {
                var entry = results[index];
                builder.AppendLine("    {");
                builder.AppendLine($"      \"heroName\": \"{Escape(entry.HeroName)}\",");
                builder.AppendLine($"      \"isMainHero\": {(entry.IsMainHero ? "true" : "false")},");
                builder.AppendLine($"      \"kind\": \"{Escape(entry.Kind)}\",");
                builder.AppendLine($"      \"traitSource\": \"{Escape(entry.TraitSource)}\",");
                builder.AppendLine($"      \"archetypeId\": \"{Escape(entry.ArchetypeId)}\",");
                builder.AppendLine($"      \"archetypeName\": \"{Escape(entry.ArchetypeName)}\",");
                builder.AppendLine($"      \"source\": \"{Escape(entry.Source)}\",");
                builder.AppendLine($"      \"errors\": {StringArray(entry.Errors)},");
                builder.AppendLine($"      \"warnings\": {StringArray(entry.Warnings)}");
                builder.Append(index < results.Count - 1 ? "    }," : "    }");
                builder.AppendLine();
            }

            builder.AppendLine("  ]");
            builder.AppendLine("}");
            File.WriteAllText(Path.Combine(BasePath.Name, ApplyReportFileName), builder.ToString(), new UTF8Encoding(false));
        }

        private static void AppendConfiguration(
            StringBuilder builder,
            string propertyName,
            HeroGeneralConfiguration config,
            int indent,
            bool trailingComma)
        {
            var pad = new string(' ', indent);
            if (!string.IsNullOrEmpty(propertyName))
            {
                builder.AppendLine($"{pad}\"{Escape(propertyName)}\": {{");
            }
            else
            {
                builder.AppendLine($"{pad}{{");
            }

            var inner = new string(' ', indent + 2);
            builder.AppendLine($"{inner}\"kind\": \"{config.Kind}\",");
            builder.AppendLine($"{inner}\"archetypeId\": \"{Escape(config.ArchetypeId)}\",");
            builder.AppendLine($"{inner}\"displayName\": \"{Escape(config.DisplayName)}\",");
            builder.AppendLine($"{inner}\"culture\": \"{Escape(config.Culture)}\",");
            builder.AppendLine($"{inner}\"source\": \"{Escape(config.Source)}\",");
            builder.AppendLine($"{inner}\"traitSource\": \"{Escape(config.TraitSource)}\",");
            builder.AppendLine($"{inner}\"attributes\": {IntMap(config.Attributes)},");
            builder.AppendLine($"{inner}\"focus\": {IntMap(config.Focus)},");
            builder.AppendLine($"{inner}\"skillFloors\": {IntMap(config.SkillFloors)},");
            builder.AppendLine($"{inner}\"traits\": {IntMap(config.Traits)}");
            builder.Append(pad + "}");
            builder.AppendLine(trailingComma ? "," : string.Empty);
        }

        private static void AppendDoctrineSelections(StringBuilder builder, int indent, bool trailingComma)
        {
            var pad = new string(' ', indent);
            builder.AppendLine($"{pad}\"doctrineSelections\": {{");
            var doctrines = new[] { "SmithingCrew", "ScoutQuartermaster", "CombatEscort" };
            for (var index = 0; index < doctrines.Length; index++)
            {
                var config = HeroGeneralConfigurationRegistry.GenerateForDoctrine(doctrines[index]);
                builder.AppendLine(
                    $"{pad}  \"{Escape(doctrines[index])}\": {{ \"archetypeId\": \"{Escape(config.ArchetypeId)}\", \"displayName\": \"{Escape(config.DisplayName)}\", \"topSkill\": \"{Escape(archetypesTop(config))}\" }}"
                    + (index < doctrines.Length - 1 ? "," : string.Empty));
            }

            builder.Append(pad + "}");
            builder.AppendLine(trailingComma ? "," : string.Empty);
        }

        private static string archetypesTop(HeroGeneralConfiguration config)
        {
            return config.SkillFloors.OrderByDescending(entry => entry.Value).Select(entry => entry.Key).FirstOrDefault() ?? string.Empty;
        }

        private static void AppendBands(StringBuilder builder, int indent, bool trailingComma)
        {
            var pad = new string(' ', indent);
            builder.AppendLine($"{pad}\"skillBands\": [");
            var bands = HeroGeneralConfigurationRegistry.SkillOrder
                .Select(skill => HeroGeneralConfigurationRegistry.SkillBands.TryGetValue(skill, out var band) ? band : null)
                .Where(band => band != null)
                .ToList();
            for (var index = 0; index < bands.Count; index++)
            {
                var band = bands[index];
                builder.AppendLine(
                    $"{pad}  {{ \"skill\": \"{Escape(band.SkillId)}\", \"min\": {band.Min}, \"median\": {band.Median}, \"mean\": {band.Mean.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)}, \"max\": {band.Max}, \"ci95\": [{band.CiLow.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)}, {band.CiHigh.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)}] }}"
                    + (index < bands.Count - 1 ? "," : string.Empty));
            }

            builder.Append(pad + "]");
            builder.AppendLine(trailingComma ? "," : string.Empty);
        }

        private static string IntMap(IReadOnlyDictionary<string, int> values)
        {
            if (values == null || values.Count == 0)
            {
                return "{}";
            }

            var parts = values
                .OrderBy(entry => entry.Key, StringComparer.OrdinalIgnoreCase)
                .Select(entry => $"\"{Escape(entry.Key)}\": {entry.Value}");
            return "{ " + string.Join(", ", parts) + " }";
        }

        private static string StringArray(IEnumerable<string> values)
        {
            return "[" + string.Join(", ", values.Select(value => $"\"{Escape(value)}\"")) + "]";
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
