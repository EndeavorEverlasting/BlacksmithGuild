using System;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Settlements;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Owns the hideout pin click glitch in the nameplate UI. The nameplate hover ring
    /// (TrackButton) sits inside the settlement nameplate capsule, so a click near the
    /// right end can fall through to the capsule and run ExecuteSetCameraPosition
    /// (a small camera jump) instead of pinning. For an untracked hideout nameplate,
    /// this prefix pins the hideout through the native VisualTrackerManager and skips
    /// the camera move. For an already tracked hideout, the native camera move is kept
    /// and this patch never unpins.
    /// </summary>
    public static class HideoutPinUiPatch
    {
        private const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.hideoutpinui";
        private static bool _patchInstalled;

        public static bool Installed => _patchInstalled;

        public static bool TryInstall()
        {
            if (_patchInstalled)
            {
                return true;
            }

            try
            {
                var targetType = AccessTools.TypeByName("SandBox.ViewModelCollection.Nameplate.SettlementNameplateVM");
                var target = targetType == null ? null : AccessTools.Method(targetType, "ExecuteSetCameraPosition");
                var prefix = AccessTools.Method(typeof(HideoutPinUiPatch), nameof(ExecuteSetCameraPositionPrefix));
                if (target == null || prefix == null)
                {
                    ForgeStatus.Log("[TBG HIDEOUT PIN] nameplate pin patch target missing: ExecuteSetCameraPosition");
                    return false;
                }

                var harmony = new Harmony(HarmonyId);
                harmony.Patch(target, prefix: new HarmonyMethod(prefix));
                _patchInstalled = true;
                ForgeStatus.Log("[TBG HIDEOUT PIN] nameplate pin patch installed");
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG HIDEOUT PIN] nameplate pin patch install failed: {ex.Message}");
            }

            return _patchInstalled;
        }

        private static bool ExecuteSetCameraPositionPrefix(object __instance)
        {
            try
            {
                if (__instance == null)
                {
                    return true;
                }

                var property = AccessTools.Property(__instance.GetType(), "Settlement");
                var settlement = property?.GetValue(__instance) as Settlement;
                if (settlement == null || !settlement.IsHideout)
                {
                    return true;
                }

                var tracker = Campaign.Current?.VisualTrackerManager;
                if (tracker == null)
                {
                    return true;
                }

                if (tracker.CheckTracked(settlement))
                {
                    // Already pinned: keep native camera centering, never unpin here.
                    return true;
                }

                HideoutPinService.TryPinSettlement(settlement, HideoutPinService.UiNameplateSource, out _);
                // Skip the native camera jump for an untracked hideout nameplate.
                return false;
            }
            catch
            {
                return true;
            }
        }
    }
}
