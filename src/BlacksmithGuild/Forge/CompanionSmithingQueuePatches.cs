using System;
using System.Collections.Generic;
using HarmonyLib;
using TaleWorlds.CampaignSystem;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Reconciles the native smithy hero list with the living heroes in MobileParty.MainParty.
    /// Vanilla Helpers.CraftingHelper.GetAvailableHeroesForCrafting filters MainParty.MemberRoster
    /// by Character.IsHero; this postfix keeps the vanilla order and appends any missing party hero,
    /// then initializes their crafting stamina record through CraftingCampaignBehavior.
    /// </summary>
    internal static class CompanionSmithingQueuePatches
    {
        private const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.companionqueue";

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
                var helperType = AccessTools.TypeByName("Helpers.CraftingHelper");
                if (helperType == null)
                {
                    LogFailureOnce("Helpers.CraftingHelper type not found");
                    return false;
                }

                var target = AccessTools.Method(helperType, "GetAvailableHeroesForCrafting");
                if (target == null)
                {
                    LogFailureOnce("Helpers.CraftingHelper.GetAvailableHeroesForCrafting not found");
                    return false;
                }

                var postfix = AccessTools.Method(typeof(CompanionSmithingQueuePatches), nameof(Postfix));
                if (postfix == null)
                {
                    LogFailureOnce("CompanionSmithingQueuePatches.Postfix not found");
                    return false;
                }

                _harmony = _harmony ?? new Harmony(HarmonyId);
                _harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                _applied = true;
                GuildLog.Info(
                    "[TBG SMITHING] Companion smithing queue patch applied: Helpers.CraftingHelper.GetAvailableHeroesForCrafting postfix active.",
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                LogFailureOnce($"patch failed: {ex.Message}");
                return false;
            }
        }

        private static IEnumerable<Hero> Postfix(IEnumerable<Hero> __result)
        {
            return CompanionSmithingQueueService.ReconcileAvailableHeroes(__result);
        }

        private static void LogFailureOnce(string detail)
        {
            if (_failureLogged)
            {
                return;
            }

            _failureLogged = true;
            GuildLog.Info($"[TBG SMITHING] Companion smithing queue patch skipped: {detail}", showInGame: false);
        }
    }
}
