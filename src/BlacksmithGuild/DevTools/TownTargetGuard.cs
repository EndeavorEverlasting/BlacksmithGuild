using System;
using System.Collections.Generic;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.GameState;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Cross-lifecycle governance. A town that is under siege cannot offer its town menu.
    /// When the party arrives, the game opens the join_siege_event map menu (assault the
    /// camp, break in, do not get involved) and no town options exist.
    /// - The blacksmithing loop, resupply and the order service never target a besieged town.
    /// - The loop leaves the join_siege_event arrival menu in code (native "leave" option,
    ///   "Don't get involved.") and goes on to a non-besieged town.
    /// - Looted or raided villages (village_looted) are never targets; the loop leaves that
    ///   arrival menu in code and goes on to a friendly town.
    /// - The war-response life cycle picks the native defender option ("Break in to help
    ///   the defenders") for an owned settlement that is under siege.
    /// Only these two arrival-menu actions are coded; any other map menu yields to the
    /// operator.
    /// </summary>
    public static class TownTargetGuard
    {
        public const string SiegeArrivalMenuId = "join_siege_event";
        public const string LootedVillageMenuId = "village_looted";

        /// <summary>
        /// True when a settlement is a village that is under raid or already looted. A looted
        /// village has no market menu: the game opens village_looted instead.
        /// </summary>
        public static bool IsLootedOrRaided(Settlement settlement)
        {
            if (settlement == null)
            {
                return false;
            }

            try
            {
                if (settlement.IsRaided || settlement.IsUnderRaid)
                {
                    return true;
                }

                var village = settlement.Village;
                if (village != null)
                {
                    var state = village.VillageState;
                    if (state == Village.VillageStates.Looted || state == Village.VillageStates.BeingRaided)
                    {
                        return true;
                    }
                }
            }
            catch
            {
            }

            return false;
        }

        public static bool IsBesieged(Settlement settlement)
        {
            try
            {
                return settlement != null && (settlement.IsUnderSiege || settlement.SiegeEvent != null);
            }
            catch
            {
                return false;
            }
        }

        /// <summary>The live map menu string id while a map menu is open, else null.</summary>
        public static string CurrentMapMenuId()
        {
            try
            {
                if (GameStateManager.Current?.ActiveState is MapState mapState && mapState.AtMenu)
                {
                    return mapState.GameMenuId;
                }
            }
            catch
            {
            }

            return null;
        }

        public static bool IsSiegeArrivalMenu(string menuId)
        {
            return !string.IsNullOrEmpty(menuId)
                && menuId.IndexOf(SiegeArrivalMenuId, StringComparison.OrdinalIgnoreCase) >= 0;
        }

        public static bool IsLootedVillageMenu(string menuId)
        {
            return !string.IsNullOrEmpty(menuId)
                && menuId.IndexOf(LootedVillageMenuId, StringComparison.OrdinalIgnoreCase) >= 0;
        }

        /// <summary>
        /// Leaves the join_siege_event arrival menu with the native leave option
        /// ("Don't get involved."). Returns true only when a leave option ran.
        /// </summary>
        public static bool TryDismissSiegeArrivalMenu(out string detail)
        {
            return TryDismissArrivalMenu(out detail);
        }

        /// <summary>
        /// Leaves the village_looted arrival menu with the native leave option
        /// ("Leave..."). Returns true only when a leave option ran.
        /// </summary>
        public static bool TryDismissLootedVillageMenu(out string detail)
        {
            return TryDismissArrivalMenu(out detail);
        }

        private static bool TryDismissArrivalMenu(out string detail)
        {
            detail = null;
            var context = Campaign.Current?.CurrentMenuContext;
            var manager = Campaign.Current?.GameMenuManager;
            if (context == null || manager == null)
            {
                detail = "menu context unavailable";
                return false;
            }

            try
            {
                var count = manager.GetVirtualMenuOptionAmount(context);
                var leaveIndex = -1;
                var textLeaveIndex = -1;
                var lastEnabledIndex = -1;
                var seen = new List<string>();
                for (var i = 0; i < count; i++)
                {
                    if (!manager.GetVirtualMenuOptionConditionsHold(context, i))
                    {
                        continue;
                    }

                    var optionId = manager.GetMenuOptionIdString(context, i) ?? string.Empty;
                    var enabled = manager.GetVirtualMenuOptionIsEnabled(context, i);
                    var isLeave = manager.GetVirtualMenuOptionIsLeave(context, i);
                    var text = SafeOptionText(manager, context, i);
                    seen.Add(optionId + (enabled ? string.Empty : "(disabled)") + (isLeave ? "[leave]" : string.Empty));

                    if (!enabled)
                    {
                        continue;
                    }

                    lastEnabledIndex = i;
                    if (isLeave || LooksLikeLeaveId(optionId))
                    {
                        if (leaveIndex < 0)
                        {
                            leaveIndex = i;
                        }
                    }

                    if (LooksLikeLeaveText(text) && textLeaveIndex < 0)
                    {
                        textLeaveIndex = i;
                    }
                }

                var chosen = leaveIndex >= 0 ? leaveIndex : (textLeaveIndex >= 0 ? textLeaveIndex : -1);
                if (chosen < 0)
                {
                    detail = "no native leave option among: " + string.Join(", ", seen.ToArray());
                    return false;
                }

                var chosenId = manager.GetMenuOptionIdString(context, chosen) ?? ("#" + chosen);
                manager.RunConsequencesOfMenuOption(context, chosen);
                detail = "ran leave option '" + chosenId + "' among: " + string.Join(", ", seen.ToArray());
                return true;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return false;
            }
        }

        /// <summary>
        /// Picks the defender-side option ("Break in to help the defenders") of the
        /// join_siege_event menu. Returns true only when a defender option ran.
        /// </summary>
        public static bool TryChooseDefenderSide(out string detail)
        {
            detail = null;
            var context = Campaign.Current?.CurrentMenuContext;
            var manager = Campaign.Current?.GameMenuManager;
            if (context == null || manager == null)
            {
                detail = "menu context unavailable";
                return false;
            }

            try
            {
                var count = manager.GetVirtualMenuOptionAmount(context);
                var seen = new List<string>();
                for (var i = 0; i < count; i++)
                {
                    if (!manager.GetVirtualMenuOptionConditionsHold(context, i)
                        || !manager.GetVirtualMenuOptionIsEnabled(context, i))
                    {
                        continue;
                    }

                    var optionId = manager.GetMenuOptionIdString(context, i) ?? string.Empty;
                    var text = SafeOptionText(manager, context, i);
                    seen.Add(optionId);
                    if (optionId.IndexOf("defender", StringComparison.OrdinalIgnoreCase) >= 0
                        || optionId.IndexOf("break_in", StringComparison.OrdinalIgnoreCase) >= 0
                        || text.IndexOf("defender", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        manager.RunConsequencesOfMenuOption(context, i);
                        detail = "ran defender option '" + optionId + "' among: " + string.Join(", ", seen.ToArray());
                        return true;
                    }
                }

                detail = "no defender option among: " + string.Join(", ", seen.ToArray());
                return false;
            }
            catch (Exception ex)
            {
                detail = ex.Message;
                return false;
            }
        }

        private static string SafeOptionText(object manager, object context, int index)
        {
            try
            {
                var text = manager.GetType()
                    .GetMethod("GetVirtualMenuOptionText")
                    ?.Invoke(manager, new[] { context, (object)index });
                return text == null ? string.Empty : text.ToString();
            }
            catch
            {
                return string.Empty;
            }
        }

        private static bool LooksLikeLeaveId(string optionId)
        {
            return optionId.IndexOf("leave", StringComparison.OrdinalIgnoreCase) >= 0
                || optionId.IndexOf("ignore", StringComparison.OrdinalIgnoreCase) >= 0
                || optionId.IndexOf("dont_get_involved", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private static bool LooksLikeLeaveText(string text)
        {
            return text.IndexOf("get involved", StringComparison.OrdinalIgnoreCase) >= 0
                || text.IndexOf("leave", StringComparison.OrdinalIgnoreCase) >= 0;
        }
    }
}
