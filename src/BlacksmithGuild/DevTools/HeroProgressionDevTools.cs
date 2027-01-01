using System;
using System.Collections.Generic;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.Extensions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;

namespace BlacksmithGuild.DevTools
{
    public static class HeroProgressionDevTools
    {
        private const int SkillXpChunk = 5_000;
        private const int MaxSkillXpIterations = 50;
        public const int MaxGrantPoints = 1_000_000;
        public const int MaxUnspentPoints = 1_000_000;
        public const int MinSkillLevel = 1;
        public const int MaxSkillLevel = 1000;

        public static List<Hero> GetCompanionHeroes()
        {
            var companions = new List<Hero>();
            var mainHero = Hero.MainHero;
            if (mainHero == null)
            {
                return companions;
            }

            var seen = new HashSet<Hero>();
            void TryAddHero(Hero hero)
            {
                if (IsCompanionEligible(hero, mainHero) && seen.Add(hero))
                {
                    companions.Add(hero);
                }
            }

            var mainParty = MobileParty.MainParty;

            // Main party roster.
            try
            {
                if (mainParty?.MemberRoster != null)
                {
                    foreach (var element in mainParty.MemberRoster.GetTroopRoster())
                    {
                        TryAddHero(element.Character?.HeroObject);
                    }
                }
            }
            catch
            {
            }

            // Clan companion lists stay populated while a companion is away on a mission.
            try
            {
                var clanCompanions = mainHero.Clan?.Companions;
                if (clanCompanions != null)
                {
                    foreach (var hero in clanCompanions)
                    {
                        TryAddHero(hero);
                    }
                }
            }
            catch
            {
            }

            try
            {
                var playerClanCompanions = Clan.PlayerClan?.Companions;
                if (playerClanCompanions != null)
                {
                    foreach (var hero in playerClanCompanions)
                    {
                        TryAddHero(hero);
                    }
                }
            }
            catch
            {
            }

            // Player companions, player clan heroes (including prisoners), and main party heroes.
            try
            {
                var aliveHeroes = Hero.AllAliveHeroes;
                if (aliveHeroes != null)
                {
                    foreach (var hero in aliveHeroes)
                    {
                        if (hero == null || hero == mainHero)
                        {
                            continue;
                        }

                        var inMainParty = mainParty != null && hero.PartyBelongedTo == mainParty;
                        if (hero.IsPlayerCompanion || hero.Clan == mainHero.Clan || inMainParty
                            || HeroAutoProvisionService.IsFamilyOf(hero, mainHero))
                        {
                            TryAddHero(hero);
                        }
                    }
                }
            }
            catch
            {
            }

            // Every hero in a player-clan party: clan parties, caravans, and companions away on missions.
            try
            {
                var playerClan = mainHero.Clan;
                var parties = new List<MobileParty>(MobileParty.All);
                foreach (var party in parties)
                {
                    if (party == null)
                    {
                        continue;
                    }

                    var partyIsOurs = party == mainParty
                        || (playerClan != null && party.ActualClan == playerClan);
                    if (!partyIsOurs)
                    {
                        continue;
                    }

                    TryAddHero(party.LeaderHero);
                    if (party.MemberRoster != null)
                    {
                        foreach (var element in party.MemberRoster.GetTroopRoster())
                        {
                            TryAddHero(element.Character?.HeroObject);
                        }
                    }
                }
            }
            catch
            {
            }

            return companions;
        }

        public static List<Hero> GetPartyProgressionTargets()
        {
            return GetProgressionTargets(true);
        }

        public static List<Hero> GetProgressionTargets(bool includeCompanions)
        {
            var targets = new List<Hero>();
            var mainHero = Hero.MainHero;
            if (mainHero != null)
            {
                targets.Add(mainHero);
            }

            if (includeCompanions)
            {
                targets.AddRange(GetCompanionHeroes());
            }

            return targets;
        }

        private static bool IsCompanionEligible(Hero hero, Hero mainHero)
        {
            return hero != null
                && hero != mainHero
                && hero.IsAlive
                && hero.HeroDeveloper != null;
        }

        public static bool AddSmithingXp(Hero hero, float xpDelta)
        {
            return AddSkillXp(hero, DefaultSkills.Crafting, xpDelta);
        }

        public static bool AddSmithingFocus(Hero hero, int focusDelta)
        {
            return EnsureFocus(hero, DefaultSkills.Crafting, GetCurrentFocus(hero, DefaultSkills.Crafting) + focusDelta);
        }

        public static bool AddEnduranceAttribute(Hero hero, int attributeDelta)
        {
            return EnsureAttribute(
                hero,
                DefaultCharacterAttributes.Endurance,
                GetCurrentAttribute(hero, DefaultCharacterAttributes.Endurance) + attributeDelta);
        }

        public static bool AddUnspentAttributePoints(Hero hero, int amount)
        {
            if (hero?.HeroDeveloper == null || amount < 0 || amount > MaxGrantPoints)
            {
                return false;
            }

            try
            {
                hero.HeroDeveloper.UnspentAttributePoints = ClampAdd(hero.HeroDeveloper.UnspentAttributePoints, amount);
                return true;
            }
            catch
            {
                return false;
            }
        }

        public static bool AddUnspentFocusPoints(Hero hero, int amount)
        {
            if (hero?.HeroDeveloper == null || amount < 0 || amount > MaxGrantPoints)
            {
                return false;
            }

            try
            {
                hero.HeroDeveloper.UnspentFocusPoints = ClampAdd(hero.HeroDeveloper.UnspentFocusPoints, amount);
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static int ClampAdd(int current, int amount)
        {
            var next = (long)current + amount;
            return next > MaxUnspentPoints ? MaxUnspentPoints : (int)next;
        }

        public static bool AddSkillXp(Hero hero, SkillObject skill, float xpDelta)
        {
            if (hero?.HeroDeveloper == null || skill == null || xpDelta <= 0)
            {
                return false;
            }

            try
            {
                hero.HeroDeveloper.AddSkillXp(skill, xpDelta, false, false);
                return true;
            }
            catch
            {
                return false;
            }
        }

        public static bool SetSkillLevel(Hero hero, SkillObject skill, int targetLevel)
        {
            if (hero?.HeroDeveloper == null || skill == null || targetLevel < MinSkillLevel || targetLevel > MaxSkillLevel)
            {
                return false;
            }

            try
            {
                hero.HeroDeveloper.SetInitialSkillLevel(skill, targetLevel);
                return hero.GetSkillValue(skill) == targetLevel;
            }
            catch
            {
                return false;
            }
        }

        public static SkillObject FindSkill(string name)
        {
            if (string.IsNullOrWhiteSpace(name) || Skills.All == null)
            {
                return null;
            }

            var normalized = Normalize(name);
            foreach (var skill in Skills.All)
            {
                if (skill == null)
                {
                    continue;
                }

                if (string.Equals(skill.StringId, name, StringComparison.OrdinalIgnoreCase)
                    || Normalize(skill.StringId) == normalized
                    || Normalize(skill.Name?.ToString()) == normalized)
                {
                    return skill;
                }
            }

            return null;
        }

        public static bool EnsureAttribute(Hero hero, CharacterAttribute attribute, int target)
        {
            if (hero?.HeroDeveloper == null || attribute == null)
            {
                return false;
            }

            try
            {
                var current = hero.GetAttributeValue(attribute);
                var delta = target - current;
                if (delta <= 0)
                {
                    return true;
                }

                var developer = hero.HeroDeveloper;
                if (developer.UnspentAttributePoints < delta)
                {
                    developer.UnspentAttributePoints += delta - developer.UnspentAttributePoints;
                }

                developer.AddAttribute(attribute, delta, false);
                return hero.GetAttributeValue(attribute) >= target;
            }
            catch
            {
                return false;
            }
        }

        public static bool EnsureFocus(Hero hero, SkillObject skill, int target)
        {
            if (hero?.HeroDeveloper == null || skill == null)
            {
                return false;
            }

            try
            {
                var developer = hero.HeroDeveloper;
                var current = developer.GetFocus(skill);
                var delta = target - current;
                if (delta <= 0)
                {
                    return true;
                }

                if (developer.UnspentFocusPoints < delta)
                {
                    developer.UnspentFocusPoints += delta - developer.UnspentFocusPoints;
                }

                developer.AddFocus(skill, delta, false);
                return developer.GetFocus(skill) >= target;
            }
            catch
            {
                return false;
            }
        }

        public static bool EnsureSkillFloor(Hero hero, SkillObject skill, int targetLevel)
        {
            if (hero?.HeroDeveloper == null || skill == null || targetLevel <= 0)
            {
                return false;
            }

            try
            {
                if (hero.GetSkillValue(skill) >= targetLevel)
                {
                    return true;
                }

                for (var iteration = 0; iteration < MaxSkillXpIterations; iteration++)
                {
                    if (hero.GetSkillValue(skill) >= targetLevel)
                    {
                        return true;
                    }

                    if (!AddSkillXp(hero, skill, SkillXpChunk))
                    {
                        return false;
                    }
                }

                return hero.GetSkillValue(skill) >= targetLevel;
            }
            catch
            {
                return false;
            }
        }

        public static bool EnsurePreferredPerks(Hero hero, SkillObject skill, int achievedLevel, string archetypeId)
        {
            if (hero?.HeroDeveloper == null || skill == null || achievedLevel <= 0)
            {
                return false;
            }

            try
            {
                var preferences = CharacterPerkPreferenceRegistry.GetOrderedPreferences(archetypeId, skill.StringId);
                if (preferences.Count == 0)
                {
                    return true;
                }

                foreach (var preference in preferences)
                {
                    if (preference.Level > achievedLevel)
                    {
                        break;
                    }

                    var preferred = FindPerkById(preference.PerkId);
                    if (preferred == null)
                    {
                        return false;
                    }

                    if (hero.GetPerkValue(preferred))
                    {
                        continue;
                    }

                    if (!string.IsNullOrWhiteSpace(preference.AlternativeId))
                    {
                        var alternative = FindPerkById(preference.AlternativeId);
                        if (alternative != null && hero.GetPerkValue(alternative))
                        {
                            return false;
                        }
                    }

                    hero.HeroDeveloper.AddPerk(preferred);
                }

                return true;
            }
            catch
            {
                return false;
            }
        }

        public static PerkObject FindPerkById(string perkId)
        {
            if (string.IsNullOrWhiteSpace(perkId))
            {
                return null;
            }

            foreach (var perk in PerkObject.All)
            {
                if (perk != null && string.Equals(perk.StringId, perkId, StringComparison.OrdinalIgnoreCase))
                {
                    return perk;
                }
            }

            return null;
        }

        private static string Normalize(string value)
        {
            return string.IsNullOrWhiteSpace(value)
                ? string.Empty
                : value.Replace(" ", string.Empty).Replace("_", string.Empty).Replace("-", string.Empty).ToLowerInvariant();
        }

        private static int GetCurrentFocus(Hero hero, SkillObject skill)
        {
            try
            {
                return hero?.HeroDeveloper?.GetFocus(skill) ?? 0;
            }
            catch
            {
                return 0;
            }
        }

        private static int GetCurrentAttribute(Hero hero, CharacterAttribute attribute)
        {
            try
            {
                return hero?.GetAttributeValue(attribute) ?? 0;
            }
            catch
            {
                return 0;
            }
        }
    }
}
