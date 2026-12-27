using System;
using System.Collections;
using System.Reflection;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.Core;

namespace BlacksmithGuild.Forge
{
    internal static class SmithingStaminaReader
    {
        private static MethodInfo _getStaminaMethod;
        private static MethodInfo _setActiveHeroMethod;
        private static MethodInfo _getActiveHeroMethod;
        private static MethodInfo _getMaxStaminaMethod;
        private static FieldInfo _heroCraftingRecordsField;
        private static bool _recordsFieldResolved;
        private static bool _methodsResolved;

        public static bool TryReadStamina(Hero hero, out int current, out int max)
        {
            current = 0;
            max = 100;

            if (hero == null || Campaign.Current == null)
            {
                return false;
            }

            if (!EnsureMethodsResolved())
            {
                return false;
            }

            try
            {
                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null || _getStaminaMethod == null)
                {
                    return false;
                }

                var result = _getStaminaMethod.Invoke(behavior, new object[] { hero });
                if (result is float floatValue)
                {
                    current = (int)Math.Max(0, floatValue);
                    max = Math.Max(current, 100);
                    return true;
                }

                if (result is int intValue)
                {
                    current = Math.Max(0, intValue);
                    max = Math.Max(current, 100);
                    return true;
                }
            }
            catch
            {
                return false;
            }

            return false;
        }

        public static bool TryGetActiveCraftingHero(out Hero hero)
        {
            hero = null;
            if (Campaign.Current == null)
            {
                return false;
            }

            if (!EnsureMethodsResolved() || _getActiveHeroMethod == null)
            {
                return false;
            }

            try
            {
                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return false;
                }

                hero = _getActiveHeroMethod.Invoke(behavior, null) as Hero;
                return hero != null;
            }
            catch
            {
                hero = null;
                return false;
            }
        }

        /// <summary>
        /// Reads stamina without creating a missing HeroCraftingRecord. When recordExists is false,
        /// the game's normal first-use value (max stamina) is reported for planning purposes.
        /// </summary>
        public static bool TryPeekStamina(Hero hero, out int current, out int max, out bool recordExists)
        {
            current = 0;
            max = 100;
            recordExists = false;

            if (hero == null || Campaign.Current == null)
            {
                return false;
            }

            if (!EnsureMethodsResolved())
            {
                return false;
            }

            try
            {
                var behavior = Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>();
                if (behavior == null)
                {
                    return false;
                }

                max = ReadMaxStamina(behavior, hero);
                if (!EnsureRecordsField(behavior.GetType()))
                {
                    // Field layout differs; fall back to the native reader. This may initialize the record.
                    if (TryReadStamina(hero, out current, out max))
                    {
                        recordExists = true;
                        return true;
                    }

                    return false;
                }

                var records = _heroCraftingRecordsField.GetValue(behavior) as IDictionary;
                if (records == null)
                {
                    return false;
                }

                if (!records.Contains(hero))
                {
                    current = max;
                    recordExists = false;
                    return true;
                }

                var record = records[hero];
                if (record == null)
                {
                    current = max;
                    recordExists = false;
                    return true;
                }

                var staminaField = record.GetType().GetField(
                    "CraftingStamina",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                var staminaProperty = record.GetType().GetProperty(
                    "CraftingStamina",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
                var value = staminaField != null
                    ? staminaField.GetValue(record)
                    : staminaProperty?.GetValue(record, null);
                current = Math.Max(0, Convert.ToInt32(value ?? max));
                max = Math.Max(max, current);
                recordExists = true;
                return true;
            }
            catch
            {
                return false;
            }
        }

        public static bool TrySetActiveCraftingHero(Hero hero, out string detail)
        {
            detail = null;

            if (hero == null || Campaign.Current == null)
            {
                detail = "hero or campaign unavailable";
                return false;
            }

            if (!EnsureMethodsResolved() || _setActiveHeroMethod == null)
            {
                detail = "SetActiveCraftingHero not exposed";
                return false;
            }

            try
            {
                _setActiveHeroMethod.Invoke(
                    Campaign.Current.GetCampaignBehavior<CraftingCampaignBehavior>(),
                    new object[] { hero });
                return true;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return false;
            }
        }

        public static bool CanInvokeRefineCharcoal(Hero hero, out string detail)
        {
            return SmithingRefineApi.CanInvokeRefineCharcoal(hero, out detail);
        }

        private static bool EnsureMethodsResolved()
        {
            if (_methodsResolved)
            {
                return _getStaminaMethod != null;
            }

            _methodsResolved = true;

            try
            {
                var behaviorType = typeof(CraftingCampaignBehavior);
                _getStaminaMethod = behaviorType.GetMethod(
                    "GetHeroCraftingStamina",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);

                _setActiveHeroMethod = behaviorType.GetMethod(
                    "SetActiveCraftingHero",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);

                _getActiveHeroMethod = behaviorType.GetMethod(
                    "GetActiveCraftingHero",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);

                _getMaxStaminaMethod = behaviorType.GetMethod(
                    "GetMaxHeroCraftingStamina",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
            }
            catch
            {
                _getStaminaMethod = null;
                _setActiveHeroMethod = null;
                _getActiveHeroMethod = null;
                _getMaxStaminaMethod = null;
            }

            return _getStaminaMethod != null;
        }

        private static int ReadMaxStamina(CraftingCampaignBehavior behavior, Hero hero)
        {
            try
            {
                if (_getMaxStaminaMethod != null)
                {
                    var result = _getMaxStaminaMethod.Invoke(behavior, new object[] { hero });
                    if (result is int intValue && intValue > 0)
                    {
                        return intValue;
                    }
                }
            }
            catch
            {
            }

            try
            {
                return Math.Max(100, 100 + (int)Math.Round(hero.GetSkillValue(DefaultSkills.Crafting) * 0.5f));
            }
            catch
            {
                return 100;
            }
        }

        private static bool EnsureRecordsField(Type behaviorType)
        {
            if (_recordsFieldResolved)
            {
                return _heroCraftingRecordsField != null;
            }

            _recordsFieldResolved = true;
            try
            {
                _heroCraftingRecordsField = behaviorType.GetField(
                    "_heroCraftingRecords",
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
            }
            catch
            {
                _heroCraftingRecordsField = null;
            }

            return _heroCraftingRecordsField != null;
        }
    }
}
