using System;
using System.Collections.Generic;

namespace BlacksmithGuild.Smithing
{
    public enum SmithingTab
    {
        Smelt,
        Forge,
        Refine,
        Rest
    }

    public sealed class SmithingHeroState
    {
        public string Name { get; set; }
        public bool IsMainHero { get; set; }
        public int CraftingSkill { get; set; }
        public int Stamina { get; set; }
        public int MaxStamina { get; set; }
        public bool StaminaKnown { get; set; }

        /// <summary>True when the hero has a smithing stamina perk that speeds recovery.</summary>
        public bool DoubleRefresh { get; set; }

        public List<string> Perks { get; set; } = new List<string>();
    }

    public sealed class SmithingCurrencyTarget
    {
        public string Name { get; set; }

        /// <summary>Optional alternate token used to match item names (for example "wood" for hardwood).</summary>
        public string Match { get; set; }

        /// <summary>Desired amount of the currency in the party inventory.</summary>
        public int TargetAmount { get; set; }

        /// <summary>Amount of this currency that should not be spent as an input.</summary>
        public int KeepFloor { get; set; }

        public int Priority { get; set; } = 100;
    }

    public sealed class SmithingItemTarget
    {
        public string Name { get; set; }
        public string Match { get; set; }
        public int Quantity { get; set; } = 1;
        public int MinimumSkill { get; set; }
        public int Priority { get; set; } = 100;
    }

    public sealed class SmithingRefineFormulaInfo
    {
        public string Input1 { get; set; }
        public int Input1Count { get; set; } = 1;
        public string Input2 { get; set; }
        public int Input2Count { get; set; }
        public string Output { get; set; }
        public int OutputCount { get; set; } = 1;
        public string DisplayName { get; set; }

        /// <summary>Opaque game formula object used by the executor. Never read by the planner.</summary>
        public object FormulaHandle { get; set; }
    }

    public sealed class SmithingSmeltOption
    {
        public string WeaponItemId { get; set; }
        public string WeaponName { get; set; }
        public int Tier { get; set; }
        public int Value { get; set; }
        public int Amount { get; set; }
        public int StaminaCost { get; set; }

        /// <summary>Expected output currency name to amount. Unknown yields stay empty.</summary>
        public Dictionary<string, int> Yields { get; set; } =
            new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
    }

    public sealed class SmithingForgeOption
    {
        public string TemplateId { get; set; }
        public string ItemName { get; set; }
        public int Difficulty { get; set; }
        public int RequiredSkill { get; set; }
        public int StaminaCost { get; set; }

        public Dictionary<string, int> Materials { get; set; } =
            new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);

        public bool IsQuestOrder { get; set; }
        public string OrderId { get; set; }
        public string ClientName { get; set; }
        public string Occupation { get; set; }
        public int RewardGold { get; set; }

        /// <summary>True only when a proven headless forge execution path exists.</summary>
        public bool ExecutionSupported { get; set; }
    }

    public sealed class BlacksmithingPolicy
    {
        public int StaminaLockThreshold { get; set; } = 10;
        public int RefineStaminaCost { get; set; } = 5;
        public int SmeltStaminaCost { get; set; } = 10;
        public int ForgeStaminaCost { get; set; } = 15;
        public int MaxStepsPerRun { get; set; } = 40;
        public int MaxActionsPerRun { get; set; } = 10;
        public int CharcoalFloor { get; set; } = 2;
        public int HardwoodFloor { get; set; } = 4;

        public List<string> PreferredQuestOccupations { get; set; } =
            new List<string> { "GangLeader", "Artisan", "Merchant" };

        /// <summary>When true, double-refresh heroes are spent first so their faster recovery is never idle.</summary>
        public bool PreferDoubleRefreshFirst { get; set; }

        /// <summary>
        /// When true the lifecycle continuously refines hardwood into charcoal with the lowest-skill
        /// smiths (grunt work that levels them up) while hardwood remains above its keep floor.
        /// </summary>
        public bool RefineHardwoodToCharcoal { get; set; } = true;

        /// <summary>When true, the loop travels to the next town and buys weapons when no smeltable work remains.</summary>
        public bool ResupplyWhenNoSmeltables { get; set; } = true;

        /// <summary>Gold kept in reserve when the loop buys weapons to smelt.</summary>
        public int ResupplyGoldFloor { get; set; } = 1000;

        /// <summary>Maximum weapons the loop buys in one town during one resupply visit.</summary>
        public int ResupplyMaxWeaponsPerTown { get; set; } = 12;

        public int MovementCapacity(int stamina, int cost)
        {
            if (cost <= 0)
            {
                cost = 1;
            }

            if (stamina < StaminaLockThreshold)
            {
                return 0;
            }

            return ((stamina - StaminaLockThreshold) / cost) + 1;
        }

        public bool CanSpend(int stamina)
        {
            return stamina >= StaminaLockThreshold;
        }
    }

    public sealed class BlacksmithingState
    {
        public List<SmithingHeroState> Heroes { get; set; } = new List<SmithingHeroState>();
        public Dictionary<string, int> Inventory { get; set; } =
            new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        public List<SmithingCurrencyTarget> CurrencyTargets { get; set; } = new List<SmithingCurrencyTarget>();
        public List<SmithingItemTarget> ItemTargets { get; set; } = new List<SmithingItemTarget>();
        public List<SmithingRefineFormulaInfo> RefineFormulas { get; set; } = new List<SmithingRefineFormulaInfo>();
        public List<SmithingSmeltOption> SmeltOptions { get; set; } = new List<SmithingSmeltOption>();
        public List<SmithingForgeOption> ForgeOptions { get; set; } = new List<SmithingForgeOption>();
        public BlacksmithingPolicy Policy { get; set; } = new BlacksmithingPolicy();
    }

    public sealed class BlacksmithingStep
    {
        public int Order { get; set; }
        public SmithingTab Tab { get; set; }
        public string Action { get; set; }
        public string HeroName { get; set; }
        public string Target { get; set; }
        public string TargetItemId { get; set; }
        public string Reason { get; set; }
        public int StaminaCost { get; set; }
        public int StaminaBefore { get; set; }
        public int StaminaAfter { get; set; }
        public int MovementCapacityBefore { get; set; }
        public bool ExecutionSupported { get; set; }
        public string Occupation { get; set; }
        public string ClientName { get; set; }
        public int RewardGold { get; set; }
        public SmithingRefineFormulaInfo Formula { get; set; }
    }

    public sealed class BlacksmithingHeroForecast
    {
        public string Name { get; set; }
        public bool IsMainHero { get; set; }
        public int CraftingSkill { get; set; }
        public bool StaminaKnown { get; set; }
        public bool DoubleRefresh { get; set; }
        public int StaminaBefore { get; set; }
        public int StaminaAfter { get; set; }
        public int Movements { get; set; }
        public bool LockedAtEnd { get; set; }
    }

    public sealed class BlacksmithingPlan
    {
        public List<BlacksmithingStep> Steps { get; set; } = new List<BlacksmithingStep>();
        public List<BlacksmithingHeroForecast> Forecasts { get; set; } = new List<BlacksmithingHeroForecast>();
        public List<string> Notes { get; set; } = new List<string>();
        public bool ShouldRest { get; set; }
        public string RestReason { get; set; }
        public int TotalMovements { get; set; }
    }
}
