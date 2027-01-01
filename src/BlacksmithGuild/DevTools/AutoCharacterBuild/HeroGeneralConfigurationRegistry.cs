using System;
using System.Collections.Generic;
using System.Linq;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    public sealed class HeroConfidenceBand
    {
        public string SkillId { get; set; }
        public int Min { get; set; }
        public int Median { get; set; }
        public double Mean { get; set; }
        public int Max { get; set; }
        public double CiLow { get; set; }
        public double CiHigh { get; set; }
    }

    public sealed class HeroGeneralArchetype
    {
        public string TemplateId { get; set; }
        public string SkillSetId { get; set; }
        public string Name { get; set; }
        public string Culture { get; set; }
        public Dictionary<string, int> Traits { get; set; }
        public Dictionary<string, int> Skills { get; set; }
        public string TopSkill { get; set; }
        public int TopValue { get; set; }
    }

    /// <summary>
    /// The four configuration types. Each type has its own class so an invocation states which
    /// occasion it serves: main hero, wanderer, companion or suitor.
    /// </summary>
    public enum HeroConfigurationKind
    {
        /// <summary>Main hero / general hero. General floors only; traits are preserved as they are.</summary>
        Hero,

        /// <summary>Tavern wanderer before recruitment. Preconfigured template skills and template traits.</summary>
        Wanderer,

        /// <summary>Recruited companion. Preconfigured template skills and template traits; doctrine match when the name is unknown.</summary>
        Companion,

        /// <summary>Marriage candidate (noble). General floors and the desired suitor trait levels.</summary>
        Suitor
    }

    public class HeroGeneralConfiguration
    {
        public HeroConfigurationKind Kind { get; set; } = HeroConfigurationKind.Hero;
        public string ArchetypeId { get; set; }
        public string DisplayName { get; set; }
        public string Culture { get; set; }
        public string Source { get; set; }
        public string TraitSource { get; set; } = "preserve";
        public Dictionary<string, int> Attributes { get; set; } = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int> Focus { get; set; } = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int> SkillFloors { get; set; } = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int> Traits { get; set; } = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
    }

    /// <summary>Main hero / general hero configuration.</summary>
    public sealed class HeroConfiguration : HeroGeneralConfiguration
    {
        public HeroConfiguration()
        {
            Kind = HeroConfigurationKind.Hero;
            TraitSource = "preserve";
        }
    }

    /// <summary>Wanderer configuration for a tavern recruit from a preconfigured template.</summary>
    public sealed class WandererConfiguration : HeroGeneralConfiguration
    {
        public WandererConfiguration()
        {
            Kind = HeroConfigurationKind.Wanderer;
            TraitSource = "template";
        }
    }

    /// <summary>Companion configuration for a recruited wanderer in the player's clan or party.</summary>
    public sealed class CompanionConfiguration : HeroGeneralConfiguration
    {
        public CompanionConfiguration()
        {
            Kind = HeroConfigurationKind.Companion;
            TraitSource = "template";
        }
    }

    /// <summary>Suitor configuration for a marriage candidate.</summary>
    public sealed class SuitorConfiguration : HeroGeneralConfiguration
    {
        public SuitorConfiguration()
        {
            Kind = HeroConfigurationKind.Suitor;
            TraitSource = "suitor-desired";
        }
    }

    /// <summary>
    /// Runtime mirror of .tbg/harness/policies/hero-general-configuration.policy.json.
    /// Generates hero configurations from the game's preconfigured wanderer skill sets without the game's character-creation mechanics.
    /// </summary>
    public static class HeroGeneralConfigurationRegistry
    {
        public const string Schema = "tbg.hero-general-configuration.v1";
        public const string GeneralArchetypeId = "general";
        public const string DefaultPerkArchetypeId = CharacterPerkPreferenceRegistry.DefaultArchetypeId;

        public static readonly IReadOnlyList<string> SkillOrder = new[] { "OneHanded", "TwoHanded", "Polearm", "Bow", "Crossbow", "Throwing", "Riding", "Athletics", "Crafting", "Scouting", "Tactics", "Roguery", "Charm", "Leadership", "Trade", "Steward", "Medicine", "Engineering" };
        public static readonly IReadOnlyList<string> AttributeOrder = new[] { "vigor", "control", "endurance", "cunning", "social", "intelligence" };
        public static readonly IReadOnlyList<string> FocusOrder = new[] { "Crafting", "Trade", "Steward", "Leadership", "Riding", "Polearm", "Charm", "Tactics", "Roguery", "Medicine" };

        public static readonly IReadOnlyDictionary<string, int> GeneralAttributes = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase)
        {
            { "vigor", 10 },
            { "control", 10 },
            { "endurance", 10 },
            { "cunning", 10 },
            { "social", 10 },
            { "intelligence", 10 },
        };

        public static readonly IReadOnlyDictionary<string, int> GeneralFocus = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase)
        {
            { "Crafting", 5 },
            { "Trade", 5 },
            { "Steward", 5 },
            { "Leadership", 5 },
            { "Riding", 5 },
            { "Polearm", 5 },
            { "Charm", 5 },
            { "Tactics", 5 },
            { "Roguery", 5 },
            { "Medicine", 5 },
        };

        public static readonly IReadOnlyList<string> TraitOrder = new[] { "Valor", "Honor", "Mercy", "Generosity", "Calculating" };

        /// <summary>
        /// Desired suitor trait levels from the MarriageCandidateScanner trait weights: the four good
        /// traits count most when strengthened (+2); positive Calculating is a bad trait and is avoided.
        /// </summary>
        public static readonly IReadOnlyDictionary<string, int> SuitorTraitTargets = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase)
        {
            { "Valor", 2 },
            { "Honor", 2 },
            { "Mercy", 2 },
            { "Generosity", 2 },
            { "Calculating", -2 },
        };

        public static readonly IReadOnlyDictionary<string, int> GeneralSkillFloors = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase)
        {
            { "OneHanded", 15 },
            { "TwoHanded", 10 },
            { "Polearm", 10 },
            { "Bow", 10 },
            { "Crossbow", 20 },
            { "Throwing", 10 },
            { "Riding", 30 },
            { "Athletics", 25 },
            { "Crafting", 15 },
            { "Scouting", 30 },
            { "Tactics", 35 },
            { "Roguery", 10 },
            { "Charm", 20 },
            { "Leadership", 20 },
            { "Trade", 20 },
            { "Steward", 15 },
            { "Medicine", 30 },
            { "Engineering", 15 },
        };

        private static readonly Dictionary<string, HeroConfidenceBand> Bands = new Dictionary<string, HeroConfidenceBand>(StringComparer.OrdinalIgnoreCase)
        {
            { "OneHanded", new HeroConfidenceBand { SkillId = "OneHanded", Min = 15, Median = 95, Mean = 95.7, Max = 160, CiLow = 87.3, CiHigh = 104.2 } },
            { "TwoHanded", new HeroConfidenceBand { SkillId = "TwoHanded", Min = 10, Median = 60, Mean = 75.3, Max = 160, CiLow = 65.9, CiHigh = 84.7 } },
            { "Polearm", new HeroConfidenceBand { SkillId = "Polearm", Min = 10, Median = 75, Mean = 78.8, Max = 150, CiLow = 71.0, CiHigh = 86.6 } },
            { "Bow", new HeroConfidenceBand { SkillId = "Bow", Min = 10, Median = 70, Mean = 70.2, Max = 165, CiLow = 61.6, CiHigh = 78.8 } },
            { "Crossbow", new HeroConfidenceBand { SkillId = "Crossbow", Min = 20, Median = 60, Mean = 58.7, Max = 165, CiLow = 52.1, CiHigh = 65.2 } },
            { "Throwing", new HeroConfidenceBand { SkillId = "Throwing", Min = 10, Median = 80, Mean = 73.2, Max = 120, CiLow = 67.9, CiHigh = 78.6 } },
            { "Riding", new HeroConfidenceBand { SkillId = "Riding", Min = 30, Median = 75, Mean = 80.4, Max = 155, CiLow = 73.0, CiHigh = 87.9 } },
            { "Athletics", new HeroConfidenceBand { SkillId = "Athletics", Min = 25, Median = 110, Mean = 103.1, Max = 150, CiLow = 96.5, CiHigh = 109.6 } },
            { "Crafting", new HeroConfidenceBand { SkillId = "Crafting", Min = 15, Median = 40, Mean = 45.8, Max = 160, CiLow = 39.4, CiHigh = 52.3 } },
            { "Scouting", new HeroConfidenceBand { SkillId = "Scouting", Min = 30, Median = 105, Mean = 90.9, Max = 150, CiLow = 82.0, CiHigh = 99.8 } },
            { "Tactics", new HeroConfidenceBand { SkillId = "Tactics", Min = 35, Median = 65, Mean = 67.2, Max = 120, CiLow = 62.7, CiHigh = 71.6 } },
            { "Roguery", new HeroConfidenceBand { SkillId = "Roguery", Min = 10, Median = 50, Mean = 68.0, Max = 150, CiLow = 57.9, CiHigh = 78.0 } },
            { "Charm", new HeroConfidenceBand { SkillId = "Charm", Min = 20, Median = 55, Mean = 56.9, Max = 140, CiLow = 50.4, CiHigh = 63.5 } },
            { "Leadership", new HeroConfidenceBand { SkillId = "Leadership", Min = 20, Median = 50, Mean = 57.2, Max = 150, CiLow = 50.7, CiHigh = 63.6 } },
            { "Trade", new HeroConfidenceBand { SkillId = "Trade", Min = 20, Median = 60, Mean = 60.1, Max = 150, CiLow = 54.6, CiHigh = 65.6 } },
            { "Steward", new HeroConfidenceBand { SkillId = "Steward", Min = 15, Median = 45, Mean = 50.9, Max = 120, CiLow = 44.6, CiHigh = 57.2 } },
            { "Medicine", new HeroConfidenceBand { SkillId = "Medicine", Min = 30, Median = 50, Mean = 58.6, Max = 160, CiLow = 51.9, CiHigh = 65.2 } },
            { "Engineering", new HeroConfidenceBand { SkillId = "Engineering", Min = 15, Median = 35, Mean = 41.6, Max = 155, CiLow = 34.9, CiHigh = 48.3 } },
        };

        // templateId|skillSetId|culture|name|traits|18 skill values in SkillOrder
        private static readonly string[] ArchetypeRows =
        {
            "spc_wanderer_aserai_0|spc_wanderer_aserai_0_skills|aserai|the Scholar|Mercy:1,Calculating:1|30,25,35,40,35,45,65,50,55,70,75,25,110,70,85,120,95,90",
            "spc_wanderer_aserai_1|spc_wanderer_aserai_1_skills|aserai|the Golden|Generosity:-1,Calculating:1|130,120,125,50,45,60,110,105,40,65,85,35,95,90,75,80,50,45",
            "spc_wanderer_aserai_10|spc_wanderer_aserai_10_skills|aserai|the Engineer|Valor:1,Honor:1|55,45,50,50,55,60,75,65,130,70,80,40,70,65,95,85,55,155",
            "spc_wanderer_aserai_2|spc_wanderer_aserai_2_skills|aserai|the Falcon|Valor:1,Honor:1|80,50,65,140,75,110,130,95,35,120,65,45,55,60,60,50,50,35",
            "spc_wanderer_aserai_3|spc_wanderer_aserai_3_skills|aserai|the Swordsman|Valor:1,Honor:1,Mercy:-1|160,100,90,40,35,55,85,120,30,55,75,40,65,70,45,50,45,30",
            "spc_wanderer_aserai_4|spc_wanderer_aserai_4_skills|aserai|the Prince|Honor:1,Mercy:1,Generosity:1|95,75,85,60,55,50,115,80,50,70,120,35,140,150,90,110,55,60",
            "spc_wanderer_aserai_5|spc_wanderer_aserai_5_skills|aserai|the Hyena|Mercy:-1,Honor:-1,Generosity:-1|105,70,80,75,65,90,95,115,45,125,55,145,50,40,80,45,50,35",
            "spc_wanderer_aserai_6|spc_wanderer_aserai_6_skills|aserai|of the Wastes|Calculating:-1,Valor:-1|85,60,75,110,80,95,135,105,50,140,70,55,45,60,65,50,65,40",
            "spc_wanderer_aserai_7|spc_wanderer_aserai_7_skills|aserai|the Wanderer|Valor:1,Honor:1|75,55,65,100,75,85,125,95,45,135,65,50,60,55,75,60,70,45",
            "spc_wanderer_aserai_8|spc_wanderer_aserai_8_skills|aserai|the Spicevendor|Calculating:1,Valor:-1|45,35,40,40,35,45,85,60,75,80,50,55,95,65,150,110,50,45",
            "spc_wanderer_aserai_9|spc_wanderer_aserai_9_skills|aserai|the Leopardess|Honor:-1,Calculating:-1|125,80,95,90,80,110,100,120,35,130,70,140,75,55,60,45,50,30",
            "spc_wanderer_battania_0|spc_wanderer_battania_0_skills|battania|the Healer|Calculating:1,Honor:-1,Generosity:1|30,25,35,50,30,45,40,60,70,75,40,20,80,50,55,45,155,30",
            "spc_wanderer_battania_1|spc_wanderer_battania_1_skills|battania|the Red|Valor:1,Honor:-1,Calculating:-1|145,155,130,40,30,70,50,140,25,45,75,60,20,45,30,25,35,20",
            "spc_wanderer_battania_2|spc_wanderer_battania_2_skills|battania|Fairhair|Valor:1,Honor:1|80,60,75,65,55,50,85,70,40,60,110,30,135,145,75,100,45,35",
            "spc_wanderer_battania_3|spc_wanderer_battania_3_skills|battania|Ironbelly|Valor:-1,Calculating:1,Mercy:-1|125,135,120,35,30,55,45,130,50,40,80,35,40,65,45,55,60,40",
            "spc_wanderer_battania_4|spc_wanderer_battania_4_skills|battania|Horsethief|Honor:-1,Valor:1|95,50,70,80,65,85,130,100,30,115,55,140,50,35,70,30,40,25",
            "spc_wanderer_battania_5|spc_wanderer_battania_5_skills|battania|the Crude|Honor:1,Mercy:1,Valor:-1|85,55,60,75,60,80,45,105,65,110,40,120,30,25,85,35,50,45",
            "spc_wanderer_battania_6|spc_wanderer_battania_6_skills|battania|Blacktooth|Calculating:-1,Honor:-1,Generosity:-1|140,130,125,55,40,75,50,135,35,65,70,80,25,40,40,30,45,25",
            "spc_wanderer_battania_7|spc_wanderer_battania_7_skills|battania|the Wanderer|Valor:1,Honor:1|75,50,65,120,80,90,70,110,45,145,65,50,55,50,60,45,65,35",
            "spc_wanderer_battania_8|spc_wanderer_battania_8_skills|battania|the Ill-Starred|Valor:-1,Calculating:1,Mercy:1|100,60,70,85,70,95,55,115,30,125,45,135,35,20,50,25,40,20",
            "spc_wanderer_battania_9|spc_wanderer_battania_9_skills|battania|Cowthief|Valor:1,Honor:-1,Calculating:-1|90,55,65,70,60,85,95,100,40,115,50,130,60,30,80,35,45,30",
            "spc_wanderer_empire_0|spc_wanderer_empire_0_skills|empire|the Scholar|Calculating:1,Honor:1|15,10,10,10,20,10,30,25,40,35,60,10,110,50,45,120,90,130",
            "spc_wanderer_empire_1|spc_wanderer_empire_1_skills|empire|the Bull|Valor:1,Honor:1,Calculating:-1|130,150,120,20,20,40,50,140,15,30,70,25,30,60,20,25,35,20",
            "spc_wanderer_empire_10|spc_wanderer_empire_10_skills|empire|the Surgeon|Honor:1,Calculating:1,Generosity:1,Mercy:1|40,20,25,25,30,35,45,50,70,40,35,15,85,55,60,95,160,65",
            "spc_wanderer_empire_11|spc_wanderer_empire_11_skills|empire|the Dispossessed|Valor:1,Honor:1|85,65,70,75,65,80,90,105,55,110,50,70,45,40,75,60,65,45",
            "spc_wanderer_empire_2|spc_wanderer_empire_2_skills|empire|the Silent|Valor:-1,Honor:1,Generosity:1|110,40,50,90,80,100,40,120,20,140,50,130,30,25,35,20,45,25",
            "spc_wanderer_empire_3|spc_wanderer_empire_3_skills|empire|the Boar|Valor:1,Calculating:1,Mercy:-1|140,120,150,25,25,60,70,130,15,35,85,65,20,45,25,20,40,25",
            "spc_wanderer_empire_4|spc_wanderer_empire_4_skills|empire|the Robber|Honor:-1,Calculating:-1,Generosity:1|100,50,40,70,60,90,80,110,25,120,40,150,60,30,85,35,30,20",
            "spc_wanderer_empire_5|spc_wanderer_empire_5_skills|empire|the Butcher|Mercy:-1,Honor:-1,Calculating:-1|160,110,90,20,20,70,40,125,45,30,65,50,25,40,35,30,55,25",
            "spc_wanderer_empire_6|spc_wanderer_empire_6_skills|empire|of the Hills|Calculating:1,Honor:-1,Generosity:-1|80,60,70,130,110,90,50,120,40,140,65,45,35,40,50,30,60,35",
            "spc_wanderer_empire_7|spc_wanderer_empire_7_skills|empire|the Wanderer|Valor:1,Honor:1|70,40,50,90,70,80,110,100,35,150,60,40,50,45,65,40,55,30",
            "spc_wanderer_empire_8|spc_wanderer_empire_8_skills|empire|the Exile|Calculating:1,Valor:-1|120,100,80,85,75,95,60,115,20,105,70,110,25,35,30,25,45,20",
            "spc_wanderer_empire_9|spc_wanderer_empire_9_skills|empire|the Black|Honor:-1,Calculating:-1|130,50,40,100,90,120,70,125,15,135,55,145,40,20,35,15,50,15",
            "spc_wanderer_khuzait_0|spc_wanderer_khuzait_0_skills|khuzait|the Knowing|Valor:1,Calculating:1|40,30,50,65,40,55,90,60,60,80,85,30,95,75,70,105,100,75",
            "spc_wanderer_khuzait_1|spc_wanderer_khuzait_1_skills|khuzait|the Hawk|Valor:1,Honor:-1,Calculating:-1|75,50,65,160,60,70,155,80,30,110,70,45,55,65,50,45,45,35",
            "spc_wanderer_khuzait_10|spc_wanderer_khuzait_10_skills|khuzait|the Ragged|Valor:1,Honor:-1,Calculating:-1|85,60,70,75,65,80,70,100,75,110,45,125,35,30,80,40,65,50",
            "spc_wanderer_khuzait_2|spc_wanderer_khuzait_2_skills|khuzait|the Fatherless|Valor:1,Mercy:1,Generosity:1,Honor:1|95,60,70,80,65,90,85,110,40,120,55,140,65,35,70,40,50,30",
            "spc_wanderer_khuzait_3|spc_wanderer_khuzait_3_skills|khuzait|Ironeye|Valor:-1,Calculating:1,Mercy:-1|70,45,55,165,80,85,75,115,35,105,60,50,45,50,55,40,50,35",
            "spc_wanderer_khuzait_4|spc_wanderer_khuzait_4_skills|khuzait|the Outcast|Honor:1,Valor:1|110,85,95,90,75,100,105,115,45,125,70,120,40,45,60,35,55,40",
            "spc_wanderer_khuzait_5|spc_wanderer_khuzait_5_skills|khuzait|the Mad|Mercy:-1,Honor:-1|135,140,125,55,45,80,90,130,25,65,60,95,20,35,35,25,40,20",
            "spc_wanderer_khuzait_6|spc_wanderer_khuzait_6_skills|khuzait|the Grey Falcon|Honor:1,Valor:1|85,60,75,150,70,80,140,90,40,115,85,55,65,95,60,70,55,45",
            "spc_wanderer_khuzait_7|spc_wanderer_khuzait_7_skills|khuzait|the She-Wolf|Mercy:-1,Honor:-1,Valor:1|130,100,120,75,65,85,110,125,45,95,90,70,80,85,55,65,60,40",
            "spc_wanderer_khuzait_8|spc_wanderer_khuzait_8_skills|khuzait|the Alone|Valor:1,Honor:1,Mercy:-1|100,75,85,95,80,105,90,115,65,130,65,110,45,40,70,50,75,55",
            "spc_wanderer_khuzait_9|spc_wanderer_khuzait_9_skills|khuzait|the Swift|Valor:1,Generosity:1,Mercy:1|70,50,60,100,75,85,145,110,35,150,70,90,55,50,65,45,55,35",
            "spc_wanderer_sturgia_0|spc_wanderer_sturgia_0_skills|sturgia|Willowbark|Generosity:1,Mercy:1|35,25,30,40,20,45,30,55,75,65,35,25,50,40,60,45,145,35",
            "spc_wanderer_sturgia_1|spc_wanderer_sturgia_1_skills|sturgia|Breakskull|Valor:1,Calculating:-1,Mercy:-1|90,160,110,25,20,50,45,135,30,40,75,35,25,55,30,25,40,20",
            "spc_wanderer_sturgia_2|spc_wanderer_sturgia_2_skills|sturgia|the Lucky|Honor:1,Generosity:1|85,45,50,65,55,80,70,95,25,105,45,135,75,35,85,30,35,20",
            "spc_wanderer_sturgia_3|spc_wanderer_sturgia_3_skills|sturgia|Bloodaxe|Honor:1,Calculating:1|150,140,100,30,25,70,55,125,40,45,80,45,30,60,35,30,50,25",
            "spc_wanderer_sturgia_4|spc_wanderer_sturgia_4_skills|sturgia|the Fish|Calculating:-1,Mercy:-1|95,70,85,75,60,110,40,130,50,115,65,80,45,50,70,40,55,45",
            "spc_wanderer_sturgia_5|spc_wanderer_sturgia_5_skills|sturgia|Coalbiter|Valor:1,Generosity:1,Mercy:-1,Calculating:-1|110,120,105,35,30,60,50,150,35,50,70,40,25,55,40,35,60,30",
            "spc_wanderer_sturgia_6|spc_wanderer_sturgia_6_skills|sturgia|Frostbeard|Valor:-1,Generosity:1,Calculating:1|130,125,115,45,40,75,65,120,45,60,95,50,55,80,50,60,65,40",
            "spc_wanderer_sturgia_7|spc_wanderer_sturgia_7_skills|sturgia|the Accursed|Honor:-1,Mercy:-1|100,65,70,80,70,90,55,110,30,120,50,125,30,25,45,20,40,25",
            "spc_wanderer_sturgia_8|spc_wanderer_sturgia_8_skills|sturgia|the Shieldmaiden|Valor:1,Honor:1|120,90,110,50,45,65,60,115,40,55,85,35,65,75,45,50,55,35",
            "spc_wanderer_sturgia_9|spc_wanderer_sturgia_9_skills|sturgia|Longknife|Honor:-1,Calculating:1,Valor:1|140,60,75,85,75,100,70,125,35,110,65,95,45,40,50,35,50,30",
            "spc_wanderer_vlandia_0|spc_wanderer_vlandia_0_skills|vlandia|Bitterdraught|Mercy:1,Generosity:1|35,25,30,40,45,35,50,45,80,55,40,20,70,50,85,65,150,45",
            "spc_wanderer_vlandia_1|spc_wanderer_vlandia_1_skills|vlandia|the Loud|Valor:1,Generosity:-1,Calculating:-1|100,110,95,40,50,45,105,85,25,50,90,40,125,115,45,60,35,30",
            "spc_wanderer_vlandia_10|spc_wanderer_vlandia_10_skills|vlandia|the Wainwright|Calculating:1,Valor:1,Mercy:-1|50,40,45,35,40,45,75,60,145,70,55,35,65,60,115,95,45,125",
            "spc_wanderer_vlandia_11|spc_wanderer_vlandia_11_skills|vlandia|Bellowsbreath|Valor:-1,Calculating:1|65,40,50,90,165,70,75,95,35,105,55,45,40,45,50,35,45,40",
            "spc_wanderer_vlandia_12|spc_wanderer_vlandia_12_skills|vlandia|the Tracker|Mercy:1,Valor:-1|70,45,60,110,85,80,120,100,40,150,75,55,50,55,60,45,55,35",
            "spc_wanderer_vlandia_2|spc_wanderer_vlandia_2_skills|vlandia|the Brave|Valor:1,Honor:1,Generosity:1|135,125,140,50,55,60,115,110,30,65,95,35,75,100,40,55,45,35",
            "spc_wanderer_vlandia_3|spc_wanderer_vlandia_3_skills|vlandia|the Grizzled|Honor:1,Mercy:1|130,120,125,55,60,65,100,105,45,70,110,50,65,120,55,75,60,40",
            "spc_wanderer_vlandia_4|spc_wanderer_vlandia_4_skills|vlandia|the Shark|Honor:-1,Generosity:-1,Mercy:-1|140,130,135,45,50,70,110,115,25,60,85,75,50,80,45,40,40,25",
            "spc_wanderer_vlandia_5|spc_wanderer_vlandia_5_skills|vlandia|Barrelchest|Honor:1,Valor:1|125,145,120,35,40,55,95,135,40,50,80,30,60,90,45,50,50,35",
            "spc_wanderer_vlandia_6|spc_wanderer_vlandia_6_skills|vlandia|of the Hills|Calculating:1,Valor:-1|110,95,105,100,90,85,75,120,50,125,70,55,45,65,55,45,60,40",
            "spc_wanderer_vlandia_7|spc_wanderer_vlandia_7_skills|vlandia|the Huntress|Valor:1,Calculating:1|75,50,65,140,145,85,95,110,45,130,65,40,55,50,60,45,65,35",
            "spc_wanderer_vlandia_8|spc_wanderer_vlandia_8_skills|vlandia|the Smith|Generosity:1,Mercy:1,Calculating:-1|80,70,75,40,45,50,55,65,160,50,45,30,60,50,105,80,40,135",
            "spc_wanderer_vlandia_9|spc_wanderer_vlandia_9_skills|vlandia|the Bleak|Valor:1,Calculating:-1,Honor:-1,Mercy:-1|120,90,100,75,80,95,105,110,35,115,70,130,65,60,55,45,45,30",
        };

        private static readonly Dictionary<string, HeroGeneralArchetype> Archetypes = BuildArchetypes();

        public static IReadOnlyCollection<string> SupportedTemplateIds
        {
            get { return Archetypes.Keys.OrderBy(value => value, StringComparer.OrdinalIgnoreCase).ToList(); }
        }

        public static IReadOnlyCollection<string> SupportedSkillSetIds
        {
            get { return Archetypes.Values.Select(value => value.SkillSetId).OrderBy(value => value, StringComparer.OrdinalIgnoreCase).ToList(); }
        }

        public static IReadOnlyDictionary<string, HeroConfidenceBand> SkillBands
        {
            get { return Bands; }
        }

        public static IReadOnlyList<HeroGeneralArchetype> GetAllArchetypes()
        {
            return Archetypes.Values.OrderBy(value => value.TemplateId, StringComparer.OrdinalIgnoreCase).ToList();
        }

        public static bool TryGetArchetype(string id, out HeroGeneralArchetype archetype)
        {
            archetype = null;
            if (string.IsNullOrWhiteSpace(id))
            {
                return false;
            }

            var key = id.Trim();
            if (Archetypes.TryGetValue(key, out archetype))
            {
                return true;
            }

            foreach (var entry in Archetypes.Values)
            {
                if (string.Equals(entry.SkillSetId, key, StringComparison.OrdinalIgnoreCase))
                {
                    archetype = entry;
                    return true;
                }
            }

            return false;
        }

        public static HeroConfiguration GenerateHero()
        {
            var config = new HeroConfiguration();
            FillGeneral(config, GeneralArchetypeId, "general", string.Empty, "main-hero:general");
            return config;
        }

        public static SuitorConfiguration GenerateSuitor()
        {
            var config = new SuitorConfiguration();
            FillGeneral(config, GeneralArchetypeId, "suitor", string.Empty, "suitor:general");
            foreach (var entry in SuitorTraitTargets)
            {
                config.Traits[entry.Key] = entry.Value;
            }

            return config;
        }

        public static WandererConfiguration GenerateWanderer(string templateIdOrSkillSetId)
        {
            HeroGeneralArchetype archetype;
            if (!TryGetArchetype(templateIdOrSkillSetId, out archetype))
            {
                var fallback = new WandererConfiguration();
                FillGeneral(fallback, GeneralArchetypeId, "wanderer", string.Empty, "wanderer:general");
                return fallback;
            }

            var config = new WandererConfiguration();
            FillFromArchetype(config, archetype, "preconfiguration:" + archetype.SkillSetId);
            return config;
        }

        public static CompanionConfiguration GenerateCompanion(string templateIdOrSkillSetId)
        {
            HeroGeneralArchetype archetype;
            if (!TryGetArchetype(templateIdOrSkillSetId, out archetype))
            {
                return GenerateCompanionForDoctrine("SmithingCrew");
            }

            var config = new CompanionConfiguration();
            FillFromArchetype(config, archetype, "template:" + archetype.SkillSetId);
            return config;
        }

        public static CompanionConfiguration GenerateCompanionForDoctrine(string doctrineLabel)
        {
            var best = PickForDoctrine(doctrineLabel, null);
            if (best == null)
            {
                var fallback = new CompanionConfiguration();
                FillGeneral(fallback, GeneralArchetypeId, "companion", string.Empty, "companion:general");
                return fallback;
            }

            var config = new CompanionConfiguration();
            FillFromArchetype(config, best, "companion-doctrine:" + NormalizeDoctrine(doctrineLabel));
            return config;
        }

        public static CompanionConfiguration GenerateCompanionForCulture(string culture, string doctrineLabel)
        {
            var best = PickForDoctrine(doctrineLabel, culture);
            if (best == null)
            {
                return GenerateCompanionForDoctrine(doctrineLabel);
            }

            var config = new CompanionConfiguration();
            FillFromArchetype(config, best, "companion-culture:" + culture + ",doctrine:" + NormalizeDoctrine(doctrineLabel));
            return config;
        }

        public static HeroGeneralConfiguration GenerateByKind(HeroConfigurationKind kind, string templateIdOrSkillSetId, string doctrineLabel = null)
        {
            switch (kind)
            {
                case HeroConfigurationKind.Wanderer:
                    return GenerateWanderer(templateIdOrSkillSetId);
                case HeroConfigurationKind.Companion:
                    if (!string.IsNullOrWhiteSpace(templateIdOrSkillSetId))
                    {
                        return GenerateCompanion(templateIdOrSkillSetId);
                    }

                    return GenerateCompanionForDoctrine(doctrineLabel);
                case HeroConfigurationKind.Suitor:
                    return GenerateSuitor();
                default:
                    return GenerateHero();
            }
        }

        public static HeroGeneralConfiguration GenerateGeneral()
        {
            return GenerateHero();
        }

        /// <summary>
        /// Picks the preconfigured wanderer that best matches a tavern hero doctrine label:
        /// SmithingCrew, ScoutQuartermaster, CombatEscort.
        /// </summary>
        public static WandererConfiguration GenerateForDoctrine(string doctrineLabel)
        {
            var best = PickForDoctrine(doctrineLabel, null);
            if (best == null)
            {
                return GenerateWanderer(null);
            }

            var config = new WandererConfiguration();
            FillFromArchetype(config, best, "doctrine:" + NormalizeDoctrine(doctrineLabel));
            return config;
        }

        public static WandererConfiguration GenerateForCulture(string culture, string doctrineLabel)
        {
            var best = PickForDoctrine(doctrineLabel, culture);
            if (best == null)
            {
                return GenerateForDoctrine(doctrineLabel);
            }

            var config = new WandererConfiguration();
            FillFromArchetype(config, best, "culture:" + culture + ",doctrine:" + NormalizeDoctrine(doctrineLabel));
            return config;
        }

        private static string NormalizeDoctrine(string doctrineLabel)
        {
            return string.IsNullOrWhiteSpace(doctrineLabel) ? "SmithingCrew" : doctrineLabel.Trim();
        }

        private static HeroGeneralArchetype PickForDoctrine(string doctrineLabel, string culture)
        {
            var key = NormalizeDoctrine(doctrineLabel);
            var weights = BuildDoctrineWeights(key);
            HeroGeneralArchetype best = null;
            double bestScore = double.NegativeInfinity;
            foreach (var archetype in Archetypes.Values.OrderBy(value => value.TemplateId, StringComparer.OrdinalIgnoreCase))
            {
                if (!string.IsNullOrWhiteSpace(culture)
                    && !string.Equals(archetype.Culture, culture.Trim(), StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                double score = 0;
                foreach (var weight in weights)
                {
                    int value;
                    if (archetype.Skills.TryGetValue(weight.Key, out value))
                    {
                        score += value * weight.Value;
                    }
                }

                if (score > bestScore)
                {
                    bestScore = score;
                    best = archetype;
                }
            }

            return best;
        }

        public static bool TryMatchArchetypeByName(string heroName, string culture, out HeroGeneralArchetype archetype)
        {
            archetype = null;
            if (string.IsNullOrWhiteSpace(heroName))
            {
                return false;
            }

            var name = heroName.Trim();
            var matches = new List<HeroGeneralArchetype>();
            foreach (var entry in Archetypes.Values)
            {
                if (string.Equals(name, entry.Name, StringComparison.OrdinalIgnoreCase)
                    || name.EndsWith(" " + entry.Name, StringComparison.OrdinalIgnoreCase)
                    || name.StartsWith(entry.Name + " ", StringComparison.OrdinalIgnoreCase))
                {
                    matches.Add(entry);
                }
            }

            if (matches.Count == 0)
            {
                return false;
            }

            if (matches.Count > 1 && !string.IsNullOrWhiteSpace(culture))
            {
                var cultureMatches = matches.Where(entry => string.Equals(entry.Culture, culture.Trim(), StringComparison.OrdinalIgnoreCase)).ToList();
                if (cultureMatches.Count > 0)
                {
                    matches = cultureMatches;
                }
            }

            archetype = matches[0];
            return true;
        }

        private static void FillFromArchetype(HeroGeneralConfiguration config, HeroGeneralArchetype archetype, string source)
        {
            FillGeneral(config, archetype.TemplateId, archetype.Name, archetype.Culture, source);
            foreach (var entry in archetype.Skills)
            {
                config.SkillFloors[entry.Key] = entry.Value;
            }

            foreach (var entry in archetype.Traits)
            {
                config.Traits[entry.Key] = entry.Value;
            }
        }

        private static void FillGeneral(HeroGeneralConfiguration config, string archetypeId, string displayName, string culture, string source)
        {
            config.ArchetypeId = archetypeId;
            config.DisplayName = displayName;
            config.Culture = culture;
            config.Source = source;

            foreach (var entry in GeneralAttributes)
            {
                config.Attributes[entry.Key] = entry.Value;
            }

            foreach (var entry in GeneralFocus)
            {
                config.Focus[entry.Key] = entry.Value;
            }

            foreach (var entry in GeneralSkillFloors)
            {
                config.SkillFloors[entry.Key] = entry.Value;
            }
        }

        private static Dictionary<string, double> BuildDoctrineWeights(string doctrineLabel)
        {
            var weights = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
            if (string.Equals(doctrineLabel, "ScoutQuartermaster", StringComparison.OrdinalIgnoreCase))
            {
                weights["Scouting"] = 2;
                weights["Riding"] = 2;
                weights["Steward"] = 4;
                weights["Trade"] = 3;
            }
            else if (string.Equals(doctrineLabel, "CombatEscort", StringComparison.OrdinalIgnoreCase))
            {
                weights["Polearm"] = 1;
                weights["Bow"] = 1;
                weights["OneHanded"] = 1;
                weights["Leadership"] = 1;
            }
            else
            {
                weights["Crafting"] = 5;
                weights["Steward"] = 4;
                weights["Trade"] = 3;
                weights["Medicine"] = 3;
            }

            return weights;
        }

        private static Dictionary<string, HeroGeneralArchetype> BuildArchetypes()
        {
            var archetypes = new Dictionary<string, HeroGeneralArchetype>(StringComparer.OrdinalIgnoreCase);
            foreach (var row in ArchetypeRows)
            {
                var parts = row.Split('|');
                if (parts.Length < 6)
                {
                    continue;
                }

                var skills = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                var values = parts[5].Split(',');
                for (var index = 0; index < SkillOrder.Count && index < values.Length; index++)
                {
                    int value;
                    if (int.TryParse(values[index], out value))
                    {
                        skills[SkillOrder[index]] = value;
                    }
                }

                var traits = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                foreach (var trait in parts[4].Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries))
                {
                    var pair = trait.Split(':');
                    int value;
                    if (pair.Length == 2 && int.TryParse(pair[1], out value))
                    {
                        traits[pair[0]] = value;
                    }
                }

                var topSkill = string.Empty;
                var topValue = 0;
                foreach (var entry in skills)
                {
                    if (entry.Value > topValue)
                    {
                        topValue = entry.Value;
                        topSkill = entry.Key;
                    }
                }

                archetypes[parts[0]] = new HeroGeneralArchetype
                {
                    TemplateId = parts[0],
                    SkillSetId = parts[1],
                    Culture = parts[2],
                    Name = parts[3],
                    Traits = traits,
                    Skills = skills,
                    TopSkill = topSkill,
                    TopValue = topValue
                };
            }

            return archetypes;
        }
    }
}
