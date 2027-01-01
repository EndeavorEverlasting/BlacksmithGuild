using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.Extensions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    /// <summary>
    /// Deterministic companion progression parity. Raises every companion's attribute values and
    /// per-skill focus points to at least the main hero's values, then auto-selects the codified
    /// preferred perks for every reached milestone (up to the hero's current skill level) for every
    /// party hero. Each run that changes state leaves a timed receipt.
    /// Entry points:
    ///   native console: tbg.match_companions
    ///   inbox command: ApplyCompanionProgressionParity
    ///   automatic: campaign map-ready hook, daily tick and companion/hero join events
    ///   (idempotent; no receipt when nothing changes)
    /// </summary>
    public static class CompanionProgressionParityService
    {
        public const string ApplyCommand = "ApplyCompanionProgressionParity";
        public const string ConsoleCommand = "tbg.match_companions";
        public const string ResultFileName = "BlacksmithGuild_CompanionProgressionParity.json";
        public const string ReceiptLedgerFileName = "BlacksmithGuild_CompanionProgressionParity.receipt.jsonl";
        public const string ResultSchema = "tbg.companion-progression-parity/v1";

        private static Campaign _campaign;

        public static string LastFailReason { get; private set; }
        public static string LastSummary { get; private set; }
        public static bool LastRunChanged { get; private set; }

        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);
        public static string ReceiptLedgerPath => Path.Combine(BasePath.Name, ReceiptLedgerFileName);

        private const string Usage =
            "Usage: tbg.match_companions (no arguments). Raises companion attributes and focus to match the main hero and auto-picks preferred perks up to achieved skill levels.";

        [CommandLineFunctionality.CommandLineArgumentFunction("match_companions", "tbg")]
        public static string MatchCompanionsNativeConsoleCommand(List<string> arguments)
        {
            if (HasArguments(arguments))
            {
                return Usage;
            }

            return TryApply("console." + ConsoleCommand, auto: false)
                ? LastSummary
                : "Companion progression parity failed: " + (LastFailReason ?? "unknown error");
        }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? "console." + name : source;
            if (HasArguments(arguments))
            {
                detail = $"Command '{name}' takes no arguments.";
                return false;
            }

            var ok = TryApply(effectiveSource, auto: false);
            detail = ok ? LastSummary : LastFailReason ?? "companion progression parity failed";
            return ok;
        }

        public static DevCommandResult TryApplyFromCommand()
        {
            return TryApply(ApplyCommand, auto: false)
                ? DevCommandResult.Success
                : DevCommandResult.Failed;
        }

        public static void OnCampaignMapReady()
        {
            RunAuto("auto:map-ready");
        }

        public static void OnDailyTick()
        {
            if (Campaign.Current == null || !GameSessionState.IsCampaignMapReady || !GameSessionState.IsMainHeroReady)
            {
                return;
            }

            RunAuto("auto:daily-tick");
        }

        /// <summary>Event hook: matches a newly joined companion at once.</summary>
        public static void OnHeroJoined(Hero hero, string source)
        {
            if (Campaign.Current == null || hero == null || hero.HeroDeveloper == null)
            {
                return;
            }

            if (!GameSessionState.IsCampaignMapReady || !GameSessionState.IsMainHeroReady)
            {
                return;
            }

            RunAuto(string.IsNullOrWhiteSpace(source) ? "auto:hero-joined" : source);
        }

        private static void RunAuto(string source)
        {
            try
            {
                if (Campaign.Current == null)
                {
                    return;
                }

                var mainHero = Hero.MainHero;
                if (mainHero == null || mainHero.HeroDeveloper == null)
                {
                    return;
                }

                if (!ReferenceEquals(Campaign.Current, _campaign))
                {
                    _campaign = Campaign.Current;
                }

                TryApply(source, auto: true);
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG COMPANION PARITY] auto failed: {ex.Message}", showInGame: false);
            }
        }

        /// <summary>Applies parity to one hero. Used by the automatic hero provision hook.</summary>
        public static bool ApplyToHero(Hero hero, string source)
        {
            if (hero == null || hero.HeroDeveloper == null)
            {
                return false;
            }

            var mainHero = Hero.MainHero;
            if (Campaign.Current == null || mainHero == null || mainHero.HeroDeveloper == null)
            {
                return false;
            }

            var effectiveSource = string.IsNullOrWhiteSpace(source) ? "auto:hero-provision" : source;
            return TryApply(effectiveSource, auto: true, new List<Hero> { hero });
        }

        private static bool TryApply(string source, bool auto, List<Hero> targetOverride = null)
        {
            LastFailReason = null;
            LastSummary = null;
            LastRunChanged = false;
            var effectiveSource = string.IsNullOrWhiteSpace(source) ? ApplyCommand : source;

            var mainHero = Hero.MainHero;
            if (Campaign.Current == null || mainHero == null || mainHero.HeroDeveloper == null)
            {
                return Fail("campaign is not ready; load a save first.");
            }

            try
            {
                var targets = targetOverride ?? HeroProgressionDevTools.GetPartyProgressionTargets();
                if (targets == null || targets.Count == 0)
                {
                    return Fail("no eligible heroes were found.");
                }

                var archetypeId = AutoCharacterBuildProfileRegistry.GetSelectedProfile()?.Id;
                var attributes = new[]
                {
                    DefaultCharacterAttributes.Vigor,
                    DefaultCharacterAttributes.Control,
                    DefaultCharacterAttributes.Endurance,
                    DefaultCharacterAttributes.Cunning,
                    DefaultCharacterAttributes.Social,
                    DefaultCharacterAttributes.Intelligence
                };
                var skills = Skills.All != null ? Skills.All.ToList() : new List<SkillObject>();

                var results = new List<HeroParityResult>();
                var receiptLines = new List<string>();
                var totalAttributesRaised = 0;
                var totalSkillsRaised = 0;
                var totalFocusRaised = 0;
                var totalPerksPicked = 0;

                foreach (var hero in targets)
                {
                    if (hero == null || hero.HeroDeveloper == null)
                    {
                        continue;
                    }

                    var isMainHero = ReferenceEquals(hero, mainHero);
                    var result = new HeroParityResult
                    {
                        Name = isMainHero ? "main hero" : SafeHeroLabel(hero),
                        HeroId = SafeHeroId(hero),
                        IsMainHero = isMainHero,
                        InMainParty = isMainHero
                            || (MobileParty.MainParty != null && ReferenceEquals(hero.PartyBelongedTo, MobileParty.MainParty))
                    };

                    if (!isMainHero)
                    {
                        ApplyAttributeParity(mainHero, hero, attributes, result);
                        ApplySkillParity(mainHero, hero, skills, result);
                        ApplyFocusParity(mainHero, hero, skills, result);
                    }

                    ApplyPreferredPerks(hero, skills, archetypeId, result);

                    totalAttributesRaised += result.AttributesChanged.Count;
                    totalSkillsRaised += result.SkillsChanged.Count;
                    totalFocusRaised += result.FocusChanged.Count;
                    totalPerksPicked += result.PerksPicked.Count;
                    results.Add(result);

                    if (result.AttributesChanged.Count > 0 || result.SkillsChanged.Count > 0 || result.FocusChanged.Count > 0 || result.PerksPicked.Count > 0)
                    {
                        receiptLines.Add(
                            $"{result.Name}: attributes raised {result.AttributesChanged.Count}, skills raised {result.SkillsChanged.Count}, focus raised {result.FocusChanged.Count}, perks picked {result.PerksPicked.Count}"
                            + (result.InMainParty ? string.Empty : " (away from main party)"));
                    }
                }

                var changed = totalAttributesRaised > 0 || totalSkillsRaised > 0 || totalFocusRaised > 0 || totalPerksPicked > 0;
                LastRunChanged = changed;

                if (!changed && auto)
                {
                    return true;
                }

                WriteResult(effectiveSource, results, totalAttributesRaised, totalSkillsRaised, totalFocusRaised, totalPerksPicked);
                AppendReceipt(effectiveSource, results, totalAttributesRaised, totalSkillsRaised, totalFocusRaised, totalPerksPicked);

                LastSummary =
                    $"Companion progression parity: matched {results.Count(entry => !entry.IsMainHero)} companion(s) to main hero, " +
                    $"attributes raised {totalAttributesRaised}, skills raised {totalSkillsRaised}, focus raised {totalFocusRaised}, perks picked {totalPerksPicked}.";

                DebugLogger.Test($"[TBG COMPANION PARITY] {LastSummary} source={effectiveSource}", showInGame: false);
                foreach (var line in receiptLines)
                {
                    DebugLogger.Test($"[TBG COMPANION PARITY] {line}", showInGame: false);
                }

                if (changed)
                {
                    NativeConsoleReceipt.EmitCert(
                        "COMPANION PARITY",
                        effectiveSource,
                        receiptLines.Count > 0 ? receiptLines : new List<string> { LastSummary },
                        passed: true);
                    InGameNotice.Success(ModDisplay.CompactLine("TBG Companions", LastSummary));
                }

                ForgeStatus.SetTest(ApplyCommand, "PASS", LastSummary);
                return true;
            }
            catch (Exception ex)
            {
                return Fail($"companion progression parity failed: {ex.Message}");
            }
        }

        private static void ApplyAttributeParity(
            Hero mainHero,
            Hero hero,
            IEnumerable<CharacterAttribute> attributes,
            HeroParityResult result)
        {
            foreach (var attribute in attributes)
            {
                if (attribute == null)
                {
                    continue;
                }

                try
                {
                    var before = hero.GetAttributeValue(attribute);
                    var reference = mainHero.GetAttributeValue(attribute);
                    if (reference <= before)
                    {
                        continue;
                    }

                    if (!HeroProgressionDevTools.EnsureAttribute(hero, attribute, reference) || hero.GetAttributeValue(attribute) < reference)
                    {
                        result.Errors.Add($"attribute {attribute.StringId}: could not reach {reference}");
                        continue;
                    }

                    result.AttributesChanged.Add(new AttributeChange
                    {
                        Attribute = attribute.StringId,
                        Before = before,
                        After = hero.GetAttributeValue(attribute)
                    });
                }
                catch (Exception ex)
                {
                    result.Warnings.Add($"attribute {attribute?.StringId}: {ex.Message}");
                }
            }
        }

        private static void ApplySkillParity(
            Hero mainHero,
            Hero hero,
            IEnumerable<SkillObject> skills,
            HeroParityResult result)
        {
            foreach (var skill in skills)
            {
                if (skill == null)
                {
                    continue;
                }

                try
                {
                    var before = hero.GetSkillValue(skill);
                    var reference = mainHero.GetSkillValue(skill);
                    if (reference <= before)
                    {
                        continue;
                    }

                    if (!HeroProgressionDevTools.SetSkillLevel(hero, skill, reference) || hero.GetSkillValue(skill) < reference)
                    {
                        result.Errors.Add($"skill {skill.StringId}: could not reach {reference}");
                        continue;
                    }

                    result.SkillsChanged.Add(new SkillChange
                    {
                        Skill = skill.StringId,
                        Before = before,
                        After = hero.GetSkillValue(skill)
                    });
                }
                catch (Exception ex)
                {
                    result.Warnings.Add($"skill {skill?.StringId}: {ex.Message}");
                }
            }
        }

        private static void ApplyFocusParity(
            Hero mainHero,
            Hero hero,
            IEnumerable<SkillObject> skills,
            HeroParityResult result)
        {
            foreach (var skill in skills)
            {
                if (skill == null)
                {
                    continue;
                }

                try
                {
                    var before = hero.HeroDeveloper.GetFocus(skill);
                    var reference = mainHero.HeroDeveloper.GetFocus(skill);
                    if (reference <= before)
                    {
                        continue;
                    }

                    if (!HeroProgressionDevTools.EnsureFocus(hero, skill, reference) || hero.HeroDeveloper.GetFocus(skill) < reference)
                    {
                        result.Errors.Add($"focus {skill.StringId}: could not reach {reference}");
                        continue;
                    }

                    result.FocusChanged.Add(new FocusChange
                    {
                        Skill = skill.StringId,
                        Before = before,
                        After = hero.HeroDeveloper.GetFocus(skill)
                    });
                }
                catch (Exception ex)
                {
                    result.Warnings.Add($"focus {skill?.StringId}: {ex.Message}");
                }
            }
        }

        private static void ApplyPreferredPerks(
            Hero hero,
            IEnumerable<SkillObject> skills,
            string archetypeId,
            HeroParityResult result)
        {
            foreach (var skill in skills)
            {
                if (skill == null)
                {
                    continue;
                }

                try
                {
                    var preferences = CharacterPerkPreferenceRegistry.GetOrderedPreferences(archetypeId, skill.StringId);
                    if (preferences == null || preferences.Count == 0)
                    {
                        continue;
                    }

                    var achieved = hero.GetSkillValue(skill);
                    var candidates = new List<PerkCandidate>();
                    foreach (var preference in preferences)
                    {
                        if (preference.Level > achieved)
                        {
                            break;
                        }

                        var preferred = HeroProgressionDevTools.FindPerkById(preference.PerkId);
                        if (preferred == null)
                        {
                            if (!result.Errors.Contains($"perk {preference.PerkId}: not found in game data"))
                            {
                                result.Errors.Add($"perk {preference.PerkId}: not found in game data");
                            }

                            continue;
                        }

                        if (hero.GetPerkValue(preferred))
                        {
                            continue;
                        }

                        var alt = string.IsNullOrWhiteSpace(preference.AlternativeId)
                            ? null
                            : HeroProgressionDevTools.FindPerkById(preference.AlternativeId);
                        if (alt != null && hero.GetPerkValue(alt))
                        {
                            result.Conflicts.Add(
                                $"perk {preference.PerkId} skipped at {skill.StringId} {preference.Level}: alternative {preference.AlternativeId} already selected");
                            continue;
                        }

                        candidates.Add(new PerkCandidate
                        {
                            Skill = skill,
                            Perk = preferred,
                            Preference = preference
                        });
                    }

                    HeroProgressionDevTools.EnsurePreferredPerks(hero, skill, achieved, archetypeId);

                    foreach (var candidate in candidates)
                    {
                        if (hero.GetPerkValue(candidate.Perk))
                        {
                            result.PerksPicked.Add(new PerkPick
                            {
                                Skill = candidate.Skill.StringId,
                                Level = candidate.Preference.Level,
                                PerkId = candidate.Preference.PerkId,
                                PerkName = candidate.Preference.PerkName
                            });
                        }
                        else
                        {
                            result.Warnings.Add(
                                $"perk {candidate.Preference.PerkId} at {candidate.Skill.StringId} {candidate.Preference.Level}: not selected");
                        }
                    }
                }
                catch (Exception ex)
                {
                    result.Warnings.Add($"perks for {skill?.StringId}: {ex.Message}");
                }
            }
        }

        private static void WriteResult(
            string source,
            List<HeroParityResult> results,
            int attributesRaised,
            int skillsRaised,
            int focusRaised,
            int perksPicked)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine($"  \"schema\": \"{ResultSchema}\",");
                builder.AppendLine("  \"status\": \"Ok\",");
                builder.AppendLine($"  \"source\": \"{Escape(source)}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{DateTime.UtcNow:o}\",");
                builder.AppendLine("  \"referenceHero\": \"main hero\",");
                builder.AppendLine($"  \"heroCount\": {results.Count},");
                builder.AppendLine($"  \"companionCount\": {results.Count(entry => !entry.IsMainHero)},");
                builder.AppendLine($"  \"attributesRaised\": {attributesRaised},");
                builder.AppendLine($"  \"skillsRaised\": {skillsRaised},");
                builder.AppendLine($"  \"focusRaised\": {focusRaised},");
                builder.AppendLine($"  \"perksPicked\": {perksPicked},");
                builder.AppendLine("  \"heroes\": [");
                for (var index = 0; index < results.Count; index++)
                {
                    var entry = results[index];
                    builder.AppendLine("    {");
                    builder.AppendLine($"      \"name\": \"{Escape(entry.Name)}\",");
                    builder.AppendLine($"      \"heroId\": \"{Escape(entry.HeroId)}\",");
                    builder.AppendLine($"      \"isMainHero\": {(entry.IsMainHero ? "true" : "false")},");
                    builder.AppendLine($"      \"inMainParty\": {(entry.InMainParty ? "true" : "false")},");
                    builder.AppendLine("      \"attributesChanged\": [");
                    for (var i = 0; i < entry.AttributesChanged.Count; i++)
                    {
                        var change = entry.AttributesChanged[i];
                        builder.AppendLine(
                            $"        {{ \"attribute\": \"{Escape(change.Attribute)}\", \"before\": {change.Before}, \"after\": {change.After} }}"
                            + (i < entry.AttributesChanged.Count - 1 ? "," : string.Empty));
                    }

                    builder.AppendLine("      ],");
                    builder.AppendLine("      \"skillsChanged\": [");
                    for (var i = 0; i < entry.SkillsChanged.Count; i++)
                    {
                        var change = entry.SkillsChanged[i];
                        builder.AppendLine(
                            $"        {{ \"skill\": \"{Escape(change.Skill)}\", \"before\": {change.Before}, \"after\": {change.After} }}"
                            + (i < entry.SkillsChanged.Count - 1 ? "," : string.Empty));
                    }

                    builder.AppendLine("      ],");
                    builder.AppendLine("      \"focusChanged\": [");
                    for (var i = 0; i < entry.FocusChanged.Count; i++)
                    {
                        var change = entry.FocusChanged[i];
                        builder.AppendLine(
                            $"        {{ \"skill\": \"{Escape(change.Skill)}\", \"before\": {change.Before}, \"after\": {change.After} }}"
                            + (i < entry.FocusChanged.Count - 1 ? "," : string.Empty));
                    }

                    builder.AppendLine("      ],");
                    builder.AppendLine("      \"perksPicked\": [");
                    for (var i = 0; i < entry.PerksPicked.Count; i++)
                    {
                        var pick = entry.PerksPicked[i];
                        builder.AppendLine(
                            $"        {{ \"skill\": \"{Escape(pick.Skill)}\", \"level\": {pick.Level}, \"perkId\": \"{Escape(pick.PerkId)}\", \"perkName\": \"{Escape(pick.PerkName)}\" }}"
                            + (i < entry.PerksPicked.Count - 1 ? "," : string.Empty));
                    }

                    builder.AppendLine("      ],");
                    builder.AppendLine($"      \"conflicts\": {StringArray(entry.Conflicts)},");
                    builder.AppendLine($"      \"warnings\": {StringArray(entry.Warnings)},");
                    builder.AppendLine($"      \"errors\": {StringArray(entry.Errors)}");
                    builder.AppendLine(index < results.Count - 1 ? "    }," : "    }");
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(ResultPath, builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG COMPANION PARITY] could not write {ResultFileName}: {ex.Message}", showInGame: false);
            }
        }

        private static void AppendReceipt(
            string source,
            List<HeroParityResult> results,
            int attributesRaised,
            int skillsRaised,
            int focusRaised,
            int perksPicked)
        {
            try
            {
                var builder = new StringBuilder();
                builder.Append("{");
                builder.Append($"\"schema\":\"{ResultSchema}\",");
                builder.Append($"\"generatedUtc\":\"{DateTime.UtcNow:o}\",");
                builder.Append($"\"source\":\"{Escape(source)}\",");
                builder.Append($"\"heroCount\":{results.Count},");
                builder.Append($"\"companionCount\":{results.Count(entry => !entry.IsMainHero)},");
                builder.Append($"\"attributesRaised\":{attributesRaised},");
                builder.Append($"\"skillsRaised\":{skillsRaised},");
                builder.Append($"\"focusRaised\":{focusRaised},");
                builder.Append($"\"perksPicked\":{perksPicked},");
                builder.Append("\"pickedPerks\":[");
                var picks = results
                    .SelectMany(entry => entry.PerksPicked.Select(pick => new { entry.Name, Pick = pick }))
                    .ToList();
                for (var i = 0; i < picks.Count; i++)
                {
                    var item = picks[i];
                    builder.Append(
                        $"{{\"hero\":\"{Escape(item.Name)}\",\"skill\":\"{Escape(item.Pick.Skill)}\",\"level\":{item.Pick.Level},\"perkId\":\"{Escape(item.Pick.PerkId)}\"}}"
                        + (i < picks.Count - 1 ? "," : string.Empty));
                }

                builder.Append("]}");
                File.AppendAllText(ReceiptLedgerPath, builder + "\n", new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG COMPANION PARITY] could not append receipt ledger: {ex.Message}", showInGame: false);
            }
        }

        private static bool HasArguments(List<string> arguments)
        {
            return arguments != null && arguments.Exists(argument => !string.IsNullOrWhiteSpace(argument));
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
                .Replace("\n", "\\n")
                .Replace("\t", "\\t");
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

        private static string SafeHeroId(Hero hero)
        {
            try
            {
                if (!string.IsNullOrWhiteSpace(hero?.StringId))
                {
                    return hero.StringId;
                }

                return hero?.Name?.ToString() ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        private static bool Fail(string reason)
        {
            LastFailReason = reason;
            DebugLogger.Test($"[TBG COMPANION PARITY] failed: {reason}", showInGame: false);
            ForgeStatus.SetTest(ApplyCommand, "FAIL", reason);
            return false;
        }

        private sealed class HeroParityResult
        {
            public string Name;
            public string HeroId;
            public bool IsMainHero;
            public bool InMainParty;
            public List<AttributeChange> AttributesChanged = new List<AttributeChange>();
            public List<SkillChange> SkillsChanged = new List<SkillChange>();
            public List<FocusChange> FocusChanged = new List<FocusChange>();
            public List<PerkPick> PerksPicked = new List<PerkPick>();
            public List<string> Conflicts = new List<string>();
            public List<string> Warnings = new List<string>();
            public List<string> Errors = new List<string>();
        }

        private sealed class AttributeChange
        {
            public string Attribute;
            public int Before;
            public int After;
        }

        private sealed class SkillChange
        {
            public string Skill;
            public int Before;
            public int After;
        }

        private sealed class FocusChange
        {
            public string Skill;
            public int Before;
            public int After;
        }

        private sealed class PerkPick
        {
            public string Skill;
            public int Level;
            public string PerkId;
            public string PerkName;
        }

        private sealed class PerkCandidate
        {
            public SkillObject Skill;
            public PerkObject Perk;
            public CharacterPerkPreference Preference;
        }
    }
}
