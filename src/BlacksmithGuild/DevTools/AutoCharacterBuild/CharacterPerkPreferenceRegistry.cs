using System;
using System.Collections.Generic;
using System.Linq;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    public sealed class CharacterPerkPreference
    {
        public string SkillId { get; set; }
        public int Level { get; set; }
        public string PerkId { get; set; }
        public string PerkName { get; set; }
        public string AlternativeId { get; set; }
        public string Reason { get; set; }
    }

    /// <summary>
    /// Runtime mirror of .tbg/harness/policies/character-perk-preferences.policy.json.
    /// Keeps perk IDs, names, milestones and alternatives aligned with the captured rules.json.
    /// </summary>
    public static class CharacterPerkPreferenceRegistry
    {
        public const string StewardSkillId = "Steward";
        public const string DefaultArchetypeId = "AseraiTradeSmithCommander";

        private static readonly Dictionary<string, Dictionary<int, CharacterPerkPreference>> Defaults = BuildDefaults();
        private static readonly Dictionary<string, Dictionary<string, Dictionary<int, CharacterPerkPreference>>> Overrides = BuildOverrides();

        public static IReadOnlyList<string> SupportedSkillIds
        {
            get { return Defaults.Keys.OrderBy(value => value, StringComparer.OrdinalIgnoreCase).ToList(); }
        }

        public static bool HasSkill(string skillId)
        {
            return !string.IsNullOrWhiteSpace(skillId) && Defaults.ContainsKey(skillId);
        }

        public static IReadOnlyList<CharacterPerkPreference> GetOrderedPreferences(string archetypeId, string skillId)
        {
            if (string.IsNullOrWhiteSpace(skillId))
            {
                return new List<CharacterPerkPreference>();
            }

            Dictionary<int, CharacterPerkPreference> defaults;
            if (!Defaults.TryGetValue(skillId, out defaults))
            {
                return new List<CharacterPerkPreference>();
            }

            var resolved = new Dictionary<int, CharacterPerkPreference>();
            foreach (var entry in defaults)
            {
                resolved[entry.Key] = entry.Value;
            }

            Dictionary<string, Dictionary<int, CharacterPerkPreference>> archetypeOverrides;
            if (!string.IsNullOrWhiteSpace(archetypeId)
                && Overrides.TryGetValue(archetypeId, out archetypeOverrides))
            {
                Dictionary<int, CharacterPerkPreference> skillOverrides;
                if (archetypeOverrides.TryGetValue(skillId, out skillOverrides))
                {
                    foreach (var entry in skillOverrides)
                    {
                        resolved[entry.Key] = entry.Value;
                    }
                }
            }

            return resolved.Values.OrderBy(value => value.Level).ToList();
        }

        public static CharacterPerkPreference GetPreference(string archetypeId, string skillId, int level)
        {
            foreach (var preference in GetOrderedPreferences(archetypeId, skillId))
            {
                if (preference.Level == level)
                {
                    return preference;
                }
            }

            return null;
        }

        public static string GetPreferredPerkId(string archetypeId, string skillId, int level)
        {
            var preference = GetPreference(archetypeId, skillId, level);
            return preference == null ? null : preference.PerkId;
        }

        private static Dictionary<string, Dictionary<int, CharacterPerkPreference>> BuildDefaults()
        {
            var skills = new Dictionary<string, Dictionary<int, CharacterPerkPreference>>(StringComparer.OrdinalIgnoreCase);
            var steward = new Dictionary<int, CharacterPerkPreference>();
            Add(steward, StewardSkillId, 25, "StewardFrugal", "Frugal", "StewardWarriorsDiet",
                "Party Leader reduces recruitment costs by 15%; Quartermaster reduces party wages by 5%.");
            Add(steward, StewardSkillId, 50, "StewardDrillSergant", "Drill Sergeant", "StewardSevenVeterans",
                "All troops gain +2 daily experience and governed towns pay 5% less garrison wages.");
            Add(steward, StewardSkillId, 75, "StewardSweatshops", "Sweatshops", "StewardStiffUpperLip",
                "Owned workshops produce 20% more and siege engines build 20% faster.");
            Add(steward, StewardSkillId, 100, "StewardPaidInPromise", "Paid in Promise", "StewardEfficientCampaigner",
                "Companion wages and recruitment fees drop 25%, and discarded armor trains troops.");
            Add(steward, StewardSkillId, 125, "StewardForeseeableFuture", "Giving Hands", "StewardLogistician",
                "Discarded weapons train troops and governed tariffs rise 10%.");
            Add(steward, StewardSkillId, 150, "StewardAidCorps", "Aid Corps", "StewardRelocation",
                "Wounded troops stop drawing wages and bound villages grow 20% more hearths.");
            Add(steward, StewardSkillId, 175, "StewardSoundReserves", "Sound Reserves", "StewardGourmet",
                "Troop upgrades cost 10% less and siege food use falls 10%.");
            Add(steward, StewardSkillId, 200, "StewardContractors", "Contractors", "StewardForcedLabor",
                "Mercenary wages and upgrades drop 25% and governed town projects are 10% stronger.");
            Add(steward, StewardSkillId, 225, "StewardArenicosHorses", "Arenicos' Horses", "StewardArenicosMules",
                "Troops carry 10% more and mount trade penalties drop 20%.");
            Add(steward, StewardSkillId, 250, "StewardMasterOfPlanning", "Master of Planning", "StewardMasterOfWarcraft",
                "Siege-camp food use drops 40% and continuous governed projects are 20% stronger.");
            Add(steward, StewardSkillId, 275, "StewardPriceOfLoyalty", "Price of Loyalty", null,
                "Final known Steward milestone: lower party costs and higher governed tax income.");
            skills[StewardSkillId] = steward;
            return skills;
        }

        private static Dictionary<string, Dictionary<string, Dictionary<int, CharacterPerkPreference>>> BuildOverrides()
        {
            var archetypes = new Dictionary<string, Dictionary<string, Dictionary<int, CharacterPerkPreference>>>(StringComparer.OrdinalIgnoreCase);
            var warCaptain = new Dictionary<string, Dictionary<int, CharacterPerkPreference>>(StringComparer.OrdinalIgnoreCase);
            var warCaptainSteward = new Dictionary<int, CharacterPerkPreference>();
            Add(warCaptainSteward, StewardSkillId, 50, "StewardSevenVeterans", "Seven Veterans", "StewardDrillSergant",
                "War Captain prefers faster experience for tier 4+ troops.");
            Add(warCaptainSteward, StewardSkillId, 250, "StewardMasterOfWarcraft", "Master of Warcraft", "StewardMasterOfPlanning",
                "War Captain values lower troop wages in a siege camp.");
            warCaptain[StewardSkillId] = warCaptainSteward;
            archetypes["WarCaptain"] = warCaptain;
            return archetypes;
        }

        private static void Add(
            Dictionary<int, CharacterPerkPreference> map,
            string skillId,
            int level,
            string perkId,
            string perkName,
            string alternativeId,
            string reason)
        {
            map[level] = new CharacterPerkPreference
            {
                SkillId = skillId,
                Level = level,
                PerkId = perkId,
                PerkName = perkName,
                AlternativeId = alternativeId,
                Reason = reason
            };
        }
    }
}
