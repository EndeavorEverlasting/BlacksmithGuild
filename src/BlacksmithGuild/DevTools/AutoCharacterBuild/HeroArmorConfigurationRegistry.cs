using System;
using System.Collections.Generic;
using System.Linq;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    /// <summary>
    /// The armor configuration types. Each type has its own class so an invocation states which
    /// occasion it serves: general hero, wanderer, companion, suitor or clan child.
    /// </summary>
    public enum HeroArmorKind
    {
        Hero,
        Wanderer,
        Companion,
        Suitor,
        Child
    }

    public sealed class HeroArmorSlotPolicy
    {
        public string Slot { get; set; }
        public int Index { get; set; }
        public string Group { get; set; }
        public bool SkillGated { get; set; }
    }

    /// <summary>Base armor configuration shared by all armor configuration types.</summary>
    public class ArmorLoadoutConfiguration
    {
        public HeroArmorKind Kind { get; set; } = HeroArmorKind.Hero;
        public string Source { get; set; } = "main-hero";
        public bool CopyBattleEquipment { get; set; } = true;
        public bool CopyCivilianEquipment { get; set; } = true;
        public bool SkipMainHero { get; set; } = true;
        public bool ClearUnusedSlots { get; set; } = true;
        public bool WeaponsSkillGated { get; set; } = true;
        public IReadOnlyList<HeroArmorSlotPolicy> Slots { get; set; } = HeroArmorConfigurationRegistry.SlotPolicies;
    }

    /// <summary>Armor configuration for a general hero or clan hero.</summary>
    public sealed class HeroArmorConfiguration : ArmorLoadoutConfiguration
    {
        public HeroArmorConfiguration()
        {
            Kind = HeroArmorKind.Hero;
            Source = "main-hero";
        }
    }

    /// <summary>Armor configuration for a tavern wanderer.</summary>
    public sealed class WandererArmorConfiguration : ArmorLoadoutConfiguration
    {
        public WandererArmorConfiguration()
        {
            Kind = HeroArmorKind.Wanderer;
            Source = "main-hero";
        }
    }

    /// <summary>Armor configuration for a recruited companion.</summary>
    public sealed class CompanionArmorConfiguration : ArmorLoadoutConfiguration
    {
        public CompanionArmorConfiguration()
        {
            Kind = HeroArmorKind.Companion;
            Source = "main-hero";
        }
    }

    /// <summary>Armor configuration for a marriage candidate.</summary>
    public sealed class SuitorArmorConfiguration : ArmorLoadoutConfiguration
    {
        public SuitorArmorConfiguration()
        {
            Kind = HeroArmorKind.Suitor;
            Source = "main-hero";
        }
    }

    /// <summary>Armor configuration for a child in the player clan.</summary>
    public sealed class ChildArmorConfiguration : ArmorLoadoutConfiguration
    {
        public ChildArmorConfiguration()
        {
            Kind = HeroArmorKind.Child;
            Source = "main-hero";
        }
    }

    /// <summary>
    /// Runtime mirror of .tbg/harness/policies/hero-armor-configuration.policy.json.
    /// Keeps the slot rules, copy policy and spawn limits in one place.
    /// </summary>
    public static class HeroArmorConfigurationRegistry
    {
        public const string Schema = "tbg.hero-armor-configuration.v1";
        public const string AutoStateFileName = "BlacksmithGuild_HeroArmorAutoApply.json";
        public const int SpawnMinAge = 6;
        public const int SpawnMaxAge = 60;
        public const int SpawnDefaultAge = 20;
        public const int SpawnPartyMinimumAge = 16;

        public static readonly IReadOnlyList<HeroArmorSlotPolicy> SlotPolicies = new[]
        {
            new HeroArmorSlotPolicy { Slot = "Weapon0", Index = 0, Group = "weapon", SkillGated = true },
            new HeroArmorSlotPolicy { Slot = "Weapon1", Index = 1, Group = "weapon", SkillGated = true },
            new HeroArmorSlotPolicy { Slot = "Weapon2", Index = 2, Group = "weapon", SkillGated = true },
            new HeroArmorSlotPolicy { Slot = "Weapon3", Index = 3, Group = "weapon", SkillGated = true },
            new HeroArmorSlotPolicy { Slot = "Head", Index = 5, Group = "armor", SkillGated = false },
            new HeroArmorSlotPolicy { Slot = "Body", Index = 6, Group = "armor", SkillGated = false },
            new HeroArmorSlotPolicy { Slot = "Leg", Index = 7, Group = "armor", SkillGated = false },
            new HeroArmorSlotPolicy { Slot = "Gloves", Index = 8, Group = "armor", SkillGated = false },
            new HeroArmorSlotPolicy { Slot = "Cape", Index = 9, Group = "armor", SkillGated = false },
            new HeroArmorSlotPolicy { Slot = "Horse", Index = 10, Group = "mount", SkillGated = false },
            new HeroArmorSlotPolicy { Slot = "HorseHarness", Index = 11, Group = "mount", SkillGated = false }
        };

        public static IReadOnlyList<string> SlotNames
        {
            get { return SlotPolicies.Select(slot => slot.Slot).ToList(); }
        }

        public static IReadOnlyList<string> WeaponSlotNames
        {
            get { return SlotPolicies.Where(slot => slot.Group == "weapon").Select(slot => slot.Slot).ToList(); }
        }

        public static IReadOnlyList<string> ArmorSlotNames
        {
            get { return SlotPolicies.Where(slot => slot.Group == "armor" || slot.Group == "mount").Select(slot => slot.Slot).ToList(); }
        }

        public static HeroArmorConfiguration GenerateHero()
        {
            return new HeroArmorConfiguration();
        }

        public static WandererArmorConfiguration GenerateWanderer()
        {
            return new WandererArmorConfiguration();
        }

        public static CompanionArmorConfiguration GenerateCompanion()
        {
            return new CompanionArmorConfiguration();
        }

        public static SuitorArmorConfiguration GenerateSuitor()
        {
            return new SuitorArmorConfiguration();
        }

        public static ChildArmorConfiguration GenerateChild()
        {
            return new ChildArmorConfiguration();
        }

        public static ArmorLoadoutConfiguration GenerateByKind(HeroArmorKind kind)
        {
            switch (kind)
            {
                case HeroArmorKind.Wanderer:
                    return GenerateWanderer();
                case HeroArmorKind.Companion:
                    return GenerateCompanion();
                case HeroArmorKind.Suitor:
                    return GenerateSuitor();
                case HeroArmorKind.Child:
                    return GenerateChild();
                default:
                    return GenerateHero();
            }
        }
    }
}
