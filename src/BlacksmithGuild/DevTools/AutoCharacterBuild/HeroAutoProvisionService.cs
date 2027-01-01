using System;
using System.Collections.Generic;
using System.Linq;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    /// <summary>
    /// Automatically provisions new heroes and family members with the same stats, preferred
    /// perks and equipment as the main hero. It reuses the existing deterministic services:
    /// HeroArmorConfigurationService copies equipment and CompanionProgressionParityService
    /// matches attributes, focus and preferred perks. Hooks: hero created, given birth, new
    /// companion, hero joined party, hero changed clan, plus the existing daily sync.
    /// </summary>
    public static class HeroAutoProvisionService
    {
        public static bool TryProvisionHero(Hero hero, string source)
        {
            try
            {
                var mainHero = Hero.MainHero;
                if (Campaign.Current == null || mainHero == null || hero == null || !hero.IsAlive)
                {
                    return false;
                }

                if (ReferenceEquals(hero, mainHero))
                {
                    return false;
                }

                if (!GameSessionState.IsCampaignMapReady || !GameSessionState.IsMainHeroReady)
                {
                    return false;
                }

                if (!IsEligible(hero, mainHero))
                {
                    return false;
                }

                var effectiveSource = string.IsNullOrWhiteSpace(source) ? "auto:hero-provision" : source;
                var armor = HeroArmorConfigurationService.ApplyToHero(hero, effectiveSource, recordProcessed: true);
                var parityOk = CompanionProgressionParityService.ApplyToHero(hero, effectiveSource);
                var armorSlots = armor != null ? armor.SlotsApplied : 0;
                var armorErrors = armor != null ? armor.Errors.Count : 0;
                var parityChanged = CompanionProgressionParityService.LastRunChanged;
                if (armorSlots > 0 || armorErrors > 0 || parityChanged || !parityOk)
                {
                    DebugLogger.Test(
                        $"[TBG HERO AUTO] {SafeHeroLabel(hero)} source={effectiveSource} armorSlots={armorSlots} " +
                        $"armorErrors={armorErrors} parityOk={parityOk} parityChanged={parityChanged} " +
                        $"family={IsFamilyOf(hero, mainHero)}",
                        showInGame: false);
                }

                return parityOk && armorErrors == 0;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG HERO AUTO] provision failed: {ex.Message}", showInGame: false);
                return false;
            }
        }

        public static void OnHeroCreated(Hero hero, bool isInitial)
        {
            if (isInitial)
            {
                return;
            }

            TryProvisionHero(hero, "event:hero-created");
        }

        public static void OnGivenBirth(Hero mother, List<Hero> children, int stillbornCount)
        {
            if (children == null)
            {
                return;
            }

            foreach (var child in children)
            {
                TryProvisionHero(child, "event:given-birth");
            }
        }

        public static void OnHeroJoined(Hero hero, string source)
        {
            TryProvisionHero(hero, string.IsNullOrWhiteSpace(source) ? "event:hero-joined" : source);
        }

        public static bool IsEligible(Hero hero, Hero mainHero)
        {
            if (hero == null || mainHero == null || ReferenceEquals(hero, mainHero) || !hero.IsAlive)
            {
                return false;
            }

            try
            {
                var mainParty = MobileParty.MainParty;
                if (mainParty != null && ReferenceEquals(hero.PartyBelongedTo, mainParty))
                {
                    return true;
                }

                var playerClan = Clan.PlayerClan ?? mainHero.Clan;
                if (playerClan != null && ReferenceEquals(hero.Clan, playerClan))
                {
                    return true;
                }

                if (SafeIsCompanion(hero))
                {
                    return true;
                }

                return IsFamilyOf(hero, mainHero);
            }
            catch
            {
                return false;
            }
        }

        public static bool IsFamilyOf(Hero hero, Hero mainHero)
        {
            if (hero == null || mainHero == null || ReferenceEquals(hero, mainHero))
            {
                return false;
            }

            try
            {
                if (ReferenceEquals(hero, mainHero.Spouse) || ReferenceEquals(mainHero, hero.Spouse))
                {
                    return true;
                }

                if (mainHero.Children != null && mainHero.Children.Any(child => ReferenceEquals(child, hero)))
                {
                    return true;
                }

                // Only spouse and direct children count as family for provisioning.
                // Parents, siblings and other relatives are not included.
            }
            catch
            {
            }

            return false;
        }

        private static bool SafeIsCompanion(Hero hero)
        {
            try
            {
                if (hero == null)
                {
                    return false;
                }

                if (hero.IsPlayerCompanion)
                {
                    return true;
                }

                var clan = Clan.PlayerClan ?? Hero.MainHero?.Clan;
                if (clan?.Companions != null)
                {
                    foreach (var companion in clan.Companions)
                    {
                        if (ReferenceEquals(companion, hero))
                        {
                            return true;
                        }
                    }
                }
            }
            catch
            {
            }

            return false;
        }

        private static string SafeHeroLabel(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? (hero?.StringId ?? "hero") : name;
            }
            catch
            {
                return "hero";
            }
        }
    }
}
