using System;

namespace BlacksmithGuild.Smithing
{
    /// <summary>
    /// Game-free math for Bannerlord blacksmithing stamina. Mirrors the live game formulas
    /// (CraftingCampaignBehavior.GetMaxHeroCraftingStamina and GetStaminaHourlyRecoveryRate):
    /// max stamina = 100 + round(craftingSkill * 0.5);
    /// hourly recovery = 5 + round(craftingSkill * 0.025) (+ perk bonus when present);
    /// recovery is applied once per in-game hour by CraftingCampaignBehavior.HourlyTick,
    /// and only while the hero is inside a settlement (hero.CurrentSettlement != null).
    /// </summary>
    public static class StaminaRegenMath
    {
        public const int BaseHourlyRecovery = 5;
        public const float SkillHourlyRecoveryFactor = 0.025f;
        public const float MaxStaminaSkillFactor = 0.5f;
        public const int BaseMaxStamina = 100;

        /// <summary>Rounds to the nearest integer with banker's rounding, matching MathF.Round.</summary>
        private static int RoundToEven(double value)
        {
            return (int)Math.Round(value, MidpointRounding.ToEven);
        }

        /// <summary>100 + round(craftingSkill * 0.5).</summary>
        public static int MaxStamina(int craftingSkill)
        {
            return BaseMaxStamina + RoundToEven(Math.Max(0, craftingSkill) * MaxStaminaSkillFactor);
        }

        /// <summary>Base hourly recovery without recovery perks: 5 + round(craftingSkill * 0.025).</summary>
        public static int BaseHourlyRecoveryRate(int craftingSkill)
        {
            return BaseHourlyRecovery + RoundToEven(Math.Max(0, craftingSkill) * SkillHourlyRecoveryFactor);
        }

        /// <summary>
        /// Full hourly recovery: base + round(base * perk.PrimaryBonus) when the hero owns the
        /// Athletics "Stamina" perk (verified against live hourly deltas: skill 206, bonus 0.5 => 15).
        /// </summary>
        public static int HourlyRecoveryRate(int craftingSkill, bool staminaPerkOwned, double staminaPerkPrimaryBonus)
        {
            var rate = BaseHourlyRecoveryRate(craftingSkill);
            if (staminaPerkOwned && staminaPerkPrimaryBonus > 0.0)
            {
                rate += RoundToEven(rate * staminaPerkPrimaryBonus);
            }

            return rate;
        }

        /// <summary>In-game hours until stamina reaches the target with the given hourly rate.</summary>
        public static int HoursToReach(int currentStamina, int targetStamina, int hourlyRate)
        {
            if (currentStamina >= targetStamina)
            {
                return 0;
            }

            if (hourlyRate <= 0)
            {
                return int.MaxValue;
            }

            return (int)Math.Ceiling((targetStamina - currentStamina) / (double)hourlyRate);
        }

        /// <summary>Stamina after a whole number of in-game waiting hours, capped at max.</summary>
        public static int StaminaAfterHours(int currentStamina, int maxStamina, int hourlyRate, int hours)
        {
            if (hours <= 0 || hourlyRate <= 0)
            {
                return Math.Min(maxStamina, Math.Max(0, currentStamina));
            }

            var projected = (long)currentStamina + (long)hourlyRate * hours;
            return (int)Math.Min(maxStamina, projected);
        }

        /// <summary>
        /// How many actions a hero can still pay for above the stamina lock, using the same
        /// formula as BlacksmithingPolicy.MovementCapacity.
        /// </summary>
        public static int ActionsAvailable(int stamina, int actionCost, int staminaLockThreshold)
        {
            var cost = actionCost <= 0 ? 1 : actionCost;
            if (stamina < staminaLockThreshold)
            {
                return 0;
            }

            return ((stamina - staminaLockThreshold) / cost) + 1;
        }

        /// <summary>
        /// Earliest number of whole waiting hours until any hero reaches a usable stamina value
        /// (staminaLockThreshold). Returns int.MaxValue when no hero can recover.
        /// </summary>
        public static int HoursUntilAnyHeroUsable(int[] stamina, int[] hourlyRates, int staminaLockThreshold)
        {
            if (stamina == null || hourlyRates == null)
            {
                return int.MaxValue;
            }

            var count = Math.Min(stamina.Length, hourlyRates.Length);
            var best = int.MaxValue;
            for (var i = 0; i < count; i++)
            {
                if (stamina[i] >= staminaLockThreshold)
                {
                    return 0;
                }

                var hours = HoursToReach(stamina[i], staminaLockThreshold, hourlyRates[i]);
                if (hours < best)
                {
                    best = hours;
                }
            }

            return best;
        }
    }
}
