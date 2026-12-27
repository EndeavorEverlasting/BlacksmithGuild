using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;
using BlacksmithGuild;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    public static class CharacterProgressionTestScenarios
    {
        public const string RichSmithingProgressionTestName = "RichSmithingProgressionTest";
        public const string AddSmithingXpCommand = "AddSmithingXp";
        public const string AddSmithingFocusCommand = "AddSmithingFocus";
        public const string AddEnduranceAttributeCommand = "AddEnduranceAttribute";
        public const string GrantProgressionPointsCommand = "GrantProgressionPoints";
        public const string PointsGrantFileName = "BlacksmithGuild_PointsGrant.json";
        public const int SmithingXpDelta = 10_000;
        public const int SmithingFocusDelta = 3;
        public const int EnduranceAttributeDelta = 1;

        public static DevCommandResult RunRichSmithingProgressionTest()
        {
            var hero = Hero.MainHero;

            DebugLogger.Test($"Scenario: {RichSmithingProgressionTestName}");

            if (hero == null)
            {
                DebugLogger.Test("FAIL — MainHero is null.");
                ForgeStatus.SetTest(RichSmithingProgressionTestName, "FAIL", "MainHero is null");
                return DevCommandResult.Failed;
            }

            var before = CharacterProgressionSnapshot.Capture(hero);
            before.Log("Smithing before");

            if (!HeroProgressionDevTools.AddSmithingXp(hero, SmithingXpDelta))
            {
                DebugLogger.Test("FAIL — could not add smithing XP.");
                ForgeStatus.SetTest(RichSmithingProgressionTestName, "FAIL", "HeroDeveloper unavailable");
                return DevCommandResult.Failed;
            }

            DebugLogger.Test($"Smithing XP added: {SmithingXpDelta:N0}");

            if (!HeroProgressionDevTools.AddSmithingFocus(hero, SmithingFocusDelta))
            {
                DebugLogger.Test("WARN — could not add smithing focus.");
            }
            else
            {
                DebugLogger.Test($"Smithing focus added: {SmithingFocusDelta}");
            }

            if (!HeroProgressionDevTools.AddEnduranceAttribute(hero, EnduranceAttributeDelta))
            {
                DebugLogger.Test("WARN — could not add endurance attribute.");
            }
            else
            {
                DebugLogger.Test($"Endurance attribute added: {EnduranceAttributeDelta}");
            }

            var after = CharacterProgressionSnapshot.Capture(hero);
            after.Log("Smithing after");

            if (before.AnyProgressionChanged(after))
            {
                DebugLogger.Test("PASS");
                ForgeStatus.SetTest(RichSmithingProgressionTestName, "PASS");
                ForgeStatus.RecordProgressionTest(
                    true,
                    before.SmithingXpAvailable ? before.SmithingXp : 0,
                    after.SmithingXpAvailable ? after.SmithingXp : 0,
                    before.SmithingFocusAvailable ? before.SmithingFocus : 0,
                    after.SmithingFocusAvailable ? after.SmithingFocus : 0,
                    before.EnduranceAvailable ? before.Endurance : 0,
                    after.EnduranceAvailable ? after.Endurance : 0
                );
                return DevCommandResult.Success;
            }

            DebugLogger.Test("FAIL — no expected progression values changed.");
            ForgeStatus.SetTest(RichSmithingProgressionTestName, "FAIL", "No progression change detected");
            ForgeStatus.RecordProgressionTest(
                false,
                before.SmithingXpAvailable ? before.SmithingXp : 0,
                after.SmithingXpAvailable ? after.SmithingXp : 0,
                before.SmithingFocusAvailable ? before.SmithingFocus : 0,
                after.SmithingFocusAvailable ? after.SmithingFocus : 0,
                before.EnduranceAvailable ? before.Endurance : 0,
                after.EnduranceAvailable ? after.Endurance : 0
            );
            return DevCommandResult.Failed;
        }

        public static DevCommandResult RunAddSmithingXpOnly()
        {
            var hero = Hero.MainHero;
            DebugLogger.Test($"Command: {AddSmithingXpCommand}");

            if (hero == null)
            {
                DebugLogger.Test("FAIL — MainHero is null.");
                return DevCommandResult.Failed;
            }

            var before = CharacterProgressionSnapshot.Capture(hero);
            DebugLogger.Test($"Smithing XP before: {(before.SmithingXpAvailable ? before.SmithingXp.ToString("N0") : "unavailable")}");

            if (!HeroProgressionDevTools.AddSmithingXp(hero, SmithingXpDelta))
            {
                DebugLogger.Test("FAIL — could not add smithing XP.");
                return DevCommandResult.Failed;
            }

            var after = CharacterProgressionSnapshot.Capture(hero);
            DebugLogger.Test($"Smithing XP added: {SmithingXpDelta:N0}");
            DebugLogger.Test($"Smithing XP after: {(after.SmithingXpAvailable ? after.SmithingXp.ToString("N0") : "unavailable")}");

            if (before.SmithingXpAvailable && after.SmithingXpAvailable && before.SmithingXp != after.SmithingXp)
            {
                DebugLogger.Test("PASS");
                return DevCommandResult.Success;
            }

            DebugLogger.Test("FAIL — smithing XP unchanged.");
            return DevCommandResult.Failed;
        }

        public static DevCommandResult RunAddSmithingFocusOnly()
        {
            var hero = Hero.MainHero;
            DebugLogger.Test($"Command: {AddSmithingFocusCommand}");

            if (hero == null)
            {
                DebugLogger.Test("FAIL — MainHero is null.");
                return DevCommandResult.Failed;
            }

            var before = CharacterProgressionSnapshot.Capture(hero);
            DebugLogger.Test($"Smithing focus before: {(before.SmithingFocusAvailable ? before.SmithingFocus.ToString() : "unavailable")}");

            if (!HeroProgressionDevTools.AddSmithingFocus(hero, SmithingFocusDelta))
            {
                DebugLogger.Test("FAIL — could not add smithing focus.");
                return DevCommandResult.Failed;
            }

            var after = CharacterProgressionSnapshot.Capture(hero);
            DebugLogger.Test($"Smithing focus added: {SmithingFocusDelta}");
            DebugLogger.Test($"Smithing focus after: {(after.SmithingFocusAvailable ? after.SmithingFocus.ToString() : "unavailable")}");

            if (before.SmithingFocusAvailable && after.SmithingFocusAvailable &&
                before.SmithingFocus != after.SmithingFocus)
            {
                DebugLogger.Test("PASS");
                return DevCommandResult.Success;
            }

            DebugLogger.Test("FAIL — smithing focus unchanged.");
            return DevCommandResult.Failed;
        }

        public static DevCommandResult RunAddEnduranceAttributeOnly()
        {
            var hero = Hero.MainHero;
            DebugLogger.Test($"Command: {AddEnduranceAttributeCommand}");

            if (hero == null)
            {
                DebugLogger.Test("FAIL — MainHero is null.");
                return DevCommandResult.Failed;
            }

            var before = CharacterProgressionSnapshot.Capture(hero);
            DebugLogger.Test($"Endurance before: {(before.EnduranceAvailable ? before.Endurance.ToString() : "unavailable")}");

            if (!HeroProgressionDevTools.AddEnduranceAttribute(hero, EnduranceAttributeDelta))
            {
                DebugLogger.Test("FAIL — could not add endurance attribute.");
                return DevCommandResult.Failed;
            }

            var after = CharacterProgressionSnapshot.Capture(hero);
            DebugLogger.Test($"Endurance attribute added: {EnduranceAttributeDelta}");
            DebugLogger.Test($"Endurance after: {(after.EnduranceAvailable ? after.Endurance.ToString() : "unavailable")}");

            if (before.EnduranceAvailable && after.EnduranceAvailable && before.Endurance != after.Endurance)
            {
                DebugLogger.Test("PASS");
                return DevCommandResult.Success;
            }

            DebugLogger.Test("FAIL — endurance unchanged.");
            return DevCommandResult.Failed;
        }

        public static DevCommandResult RunGrantProgressionPoints()
        {
            var hero = Hero.MainHero;
            DebugLogger.Test($"Command: {GrantProgressionPointsCommand}");

            if (hero?.HeroDeveloper == null)
            {
                DebugLogger.Test("FAIL — HeroDeveloper unavailable.");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "HeroDeveloper unavailable");
                return DevCommandResult.Failed;
            }

            var grantPath = Path.Combine(BasePath.Name, PointsGrantFileName);
            int attributePoints;
            int focusPoints;
            Dictionary<string, int> skillTargetValues;
            try
            {
                if (!File.Exists(grantPath))
                {
                    DebugLogger.Test($"FAIL — grant file not found: {grantPath}");
                    ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Grant file not found");
                    return DevCommandResult.Failed;
                }

                var raw = File.ReadAllText(grantPath);
                attributePoints = ReadJsonInt(raw, "addAttributePoints");
                focusPoints = ReadJsonInt(raw, "addFocusPoints");
                skillTargetValues = ReadJsonIntMap(raw, "skillTargets");
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"FAIL — could not read grant file: {ex.Message}");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Grant file unreadable");
                return DevCommandResult.Failed;
            }

            if (attributePoints < 0 || focusPoints < 0 ||
                attributePoints > HeroProgressionDevTools.MaxGrantPoints ||
                focusPoints > HeroProgressionDevTools.MaxGrantPoints ||
                (attributePoints == 0 && focusPoints == 0 && skillTargetValues.Count == 0))
            {
                DebugLogger.Test("FAIL — point values must be 0..1,000,000 and skill levels 1..1000, with at least one target above 0.");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Invalid grant values");
                return DevCommandResult.Failed;
            }

            var resolvedSkillTargets = new List<KeyValuePair<SkillObject, int>>();
            foreach (var entry in skillTargetValues)
            {
                var skill = HeroProgressionDevTools.FindSkill(entry.Key);
                if (skill == null)
                {
                    DebugLogger.Test($"FAIL — unknown skill target: {entry.Key}");
                    ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", $"Unknown skill target: {entry.Key}");
                    return DevCommandResult.Failed;
                }

                if (entry.Value < HeroProgressionDevTools.MinSkillLevel || entry.Value > HeroProgressionDevTools.MaxSkillLevel)
                {
                    DebugLogger.Test($"FAIL — skill level for {entry.Key} must be {HeroProgressionDevTools.MinSkillLevel}..{HeroProgressionDevTools.MaxSkillLevel} (got {entry.Value}).");
                    ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Invalid skill level");
                    return DevCommandResult.Failed;
                }

                resolvedSkillTargets.Add(new KeyValuePair<SkillObject, int>(skill, entry.Value));
            }

            var receiptLines = new List<string>();
            var before = CharacterProgressionSnapshot.Capture(hero);
            before.Log("Points before");
            if ((attributePoints > 0 || focusPoints > 0) && (!before.UnspentAttributeAvailable || !before.UnspentFocusAvailable))
            {
                DebugLogger.Test("FAIL — unspent point snapshot unavailable.");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Unspent point snapshot unavailable");
                return DevCommandResult.Failed;
            }

            if (attributePoints > 0 && !HeroProgressionDevTools.AddUnspentAttributePoints(hero, attributePoints))
            {
                DebugLogger.Test("FAIL — could not add unspent attribute points.");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Attribute point grant failed");
                return DevCommandResult.Failed;
            }

            if (focusPoints > 0 && !HeroProgressionDevTools.AddUnspentFocusPoints(hero, focusPoints))
            {
                DebugLogger.Test("FAIL — could not add unspent focus points.");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Focus point grant failed");
                return DevCommandResult.Failed;
            }

            var selectedProfile = AutoCharacterBuildProfileRegistry.GetSelectedProfile();
            foreach (var target in resolvedSkillTargets)
            {
                var skill = target.Key;
                var targetLevel = target.Value;
                var beforeLevel = hero.GetSkillValue(skill);
                if (!HeroProgressionDevTools.SetSkillLevel(hero, skill, targetLevel))
                {
                    DebugLogger.Test($"FAIL — could not set skill {skill.StringId} to {targetLevel} (before={beforeLevel}, after={hero.GetSkillValue(skill)}).");
                    ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", $"Skill target failed: {skill.StringId}");
                    return DevCommandResult.Failed;
                }

                var afterLevel = hero.GetSkillValue(skill);
                DebugLogger.Test($"Skill {skill.StringId}: {beforeLevel} -> {afterLevel} (target {targetLevel}).");
                receiptLines.Add($"Skill {skill.StringId}: {beforeLevel} -> {afterLevel} (target {targetLevel})");
                if (!HeroProgressionDevTools.EnsurePreferredPerks(hero, skill, afterLevel, selectedProfile?.Id))
                {
                    DebugLogger.Test($"WARN — perk preference conflict or unavailable for {skill.StringId} up to {afterLevel}; no alternative was forced.");
                }
            }

            var after = CharacterProgressionSnapshot.Capture(hero);
            after.Log("Points after");
            var expectedAttributes = Math.Min(
                HeroProgressionDevTools.MaxUnspentPoints,
                before.UnspentAttributePoints + attributePoints);
            var expectedFocus = Math.Min(
                HeroProgressionDevTools.MaxUnspentPoints,
                before.UnspentFocusPoints + focusPoints);
            if (attributePoints > 0 && after.UnspentAttributePoints != expectedAttributes)
            {
                DebugLogger.Test($"FAIL — unspent attribute points after={after.UnspentAttributePoints}, expected={expectedAttributes}.");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Attribute point total mismatch");
                return DevCommandResult.Failed;
            }

            if (focusPoints > 0 && after.UnspentFocusPoints != expectedFocus)
            {
                DebugLogger.Test($"FAIL — unspent focus points after={after.UnspentFocusPoints}, expected={expectedFocus}.");
                ForgeStatus.SetTest(GrantProgressionPointsCommand, "FAIL", "Focus point total mismatch");
                return DevCommandResult.Failed;
            }

            DebugLogger.Test(
                $"PASS — added attribute +{attributePoints}, focus +{focusPoints}, set {resolvedSkillTargets.Count} skill target(s) " +
                $"(cap {HeroProgressionDevTools.MaxUnspentPoints:N0} per point pool, skill levels {HeroProgressionDevTools.MinSkillLevel}..{HeroProgressionDevTools.MaxSkillLevel}).");
            if (attributePoints > 0 || focusPoints > 0)
            {
                receiptLines.Insert(0, $"Points: attributes {before.UnspentAttributePoints} -> {after.UnspentAttributePoints} (+{attributePoints}), focus {before.UnspentFocusPoints} -> {after.UnspentFocusPoints} (+{focusPoints})");
            }

            NativeConsoleReceipt.EmitCert("PROGRESSION GRANT", GrantProgressionPointsCommand, receiptLines, passed: true);
            ForgeStatus.SetTest(GrantProgressionPointsCommand, "PASS");
            return DevCommandResult.Success;
        }

        private static Dictionary<string, int> ReadJsonIntMap(string raw, string name)
        {
            var result = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var block = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*\\{([^}]*)\\}",
                RegexOptions.IgnoreCase | RegexOptions.Singleline);
            if (!block.Success)
            {
                return result;
            }

            foreach (Match pair in Regex.Matches(block.Groups[1].Value, "\"([^\"]+)\"\\s*:\\s*(-?\\d+)"))
            {
                var key = pair.Groups[1].Value;
                int value;
                if (!int.TryParse(pair.Groups[2].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out value))
                {
                    throw new InvalidOperationException($"Invalid integer for {name}.{key}.");
                }

                result[key] = value;
            }

            return result;
        }

        private static int ReadJsonInt(string raw, string name)
        {
            var match = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*(-?\\d+)",
                RegexOptions.IgnoreCase);
            if (!match.Success)
            {
                return 0;
            }

            int value;
            if (!int.TryParse(match.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out value))
            {
                throw new InvalidOperationException($"Invalid integer for {name}.");
            }

            return value;
        }
    }
}
