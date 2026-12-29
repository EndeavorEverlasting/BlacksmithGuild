using System;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.Core;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Harmony hook on the native crafted weapon creator. Both free-build and crafting-order
    /// weapons go through CraftingCampaignBehavior.CreateCraftedWeaponInternal, so every
    /// smithed weapon receives its maker in the title and a quality record for the hero.
    /// </summary>
    internal static class BlacksmithItemAuthorshipPatches
    {
        private const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.itemauthorship";

        private static Harmony _harmony;
        private static bool _applied;
        private static bool _failureLogged;

        public static bool IsApplied => _applied;

        public static bool TryApply()
        {
            if (_applied)
            {
                return true;
            }

            try
            {
                var target = AccessTools.Method(
                    typeof(CraftingCampaignBehavior),
                    "CreateCraftedWeaponInternal",
                    new[] { typeof(bool), typeof(Hero), typeof(WeaponDesign), typeof(ItemModifier) });
                if (target == null)
                {
                    target = AccessTools.Method(typeof(CraftingCampaignBehavior), "CreateCraftedWeaponInternal");
                }

                if (target == null)
                {
                    LogFailureOnce("CraftingCampaignBehavior.CreateCraftedWeaponInternal not found");
                    return false;
                }

                var postfix = AccessTools.Method(typeof(BlacksmithItemAuthorshipPatches), nameof(Postfix));
                if (postfix == null)
                {
                    LogFailureOnce("BlacksmithItemAuthorshipPatches.Postfix not found");
                    return false;
                }

                _harmony = _harmony ?? new Harmony(HarmonyId);
                _harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                _applied = true;
                GuildLog.Info(
                    "[TBG AUTH] item authorship patch applied: CraftingCampaignBehavior.CreateCraftedWeaponInternal postfix active.",
                    showInGame: false);
                BlacksmithItemAuthorshipService.WriteReport("patch_applied");
                return true;
            }
            catch (Exception ex)
            {
                LogFailureOnce($"patch failed: {ex.Message}");
                return false;
            }
        }

        private static void Postfix(ItemObject __result, Hero __1, WeaponDesign __2, ItemModifier __3)
        {
            try
            {
                if (__result == null || __1 == null)
                {
                    return;
                }

                BlacksmithItemAuthorshipService.ApplyAuthorship(__result, __1, __2, __3, "craft");
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG AUTH] postfix failed: {ex.Message}", showInGame: false);
            }
        }

        private static void LogFailureOnce(string detail)
        {
            if (_failureLogged)
            {
                return;
            }

            _failureLogged = true;
            GuildLog.Info($"[TBG AUTH] item authorship patch skipped: {detail}", showInGame: false);
        }
    }
}
