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
        private const int MapTimeChangeSuppressMs = 300;
        private static bool _patchInstalled;
        private static bool _timeGuardInstalled;
        private static bool _missingLogged;
        private static DateTime _nextAttemptUtc = DateTime.MinValue;
        private static DateTime _suppressMapTimeChangeUntilUtc = DateTime.MinValue;

        public static bool Installed => _patchInstalled && _timeGuardInstalled;

        public static bool TryInstall()
        {
            if (Installed)
            {
                return true;
            }

            // The nameplate view model assembly may not be loaded at module load;
            // retry once per second from OnApplicationTick until the target exists.
            var now = DateTime.UtcNow;
            if (now < _nextAttemptUtc)
            {
                return false;
            }

            _nextAttemptUtc = now.AddSeconds(1.0);
            try
            {
                var targetType = AccessTools.TypeByName("SandBox.ViewModelCollection.Nameplate.SettlementNameplateVM");
                var target = targetType == null ? null : AccessTools.Method(targetType, "ExecuteSetCameraPosition");
                var prefix = AccessTools.Method(typeof(HideoutPinUiPatch), nameof(ExecuteSetCameraPositionPrefix));
                if (!_patchInstalled)
                {
                    if (target == null || prefix == null)
                    {
                        if (!_missingLogged)
                        {
                            ForgeStatus.Log("[TBG HIDEOUT PIN] nameplate pin patch target missing: ExecuteSetCameraPosition; will retry");
                            _missingLogged = true;
                        }
                    }
                    else
                    {
                        var harmony = new Harmony(HarmonyId);
                        harmony.Patch(target, prefix: new HarmonyMethod(prefix));
                        _patchInstalled = true;
                        ForgeStatus.Log("[TBG HIDEOUT PIN] nameplate pin patch installed");
                    }
                }

                if (!_timeGuardInstalled)
                {
                    var mapScreenType = AccessTools.TypeByName("SandBox.View.Map.MapScreen");
                    var timeChangeTarget = mapScreenType == null ? null : AccessTools.Method(mapScreenType, "HandleClickTimeChange");
                    var timeChangePrefix = AccessTools.Method(typeof(HideoutPinUiPatch), nameof(MapScreenHandleClickTimeChangePrefix));
                    if (timeChangeTarget == null || timeChangePrefix == null)
                    {
                        if (!_missingLogged)
                        {
                            ForgeStatus.Log("[TBG HIDEOUT PIN] map time-change guard target missing: MapScreen.HandleClickTimeChange; will retry");
                            _missingLogged = true;
                        }
                    }
                    else
                    {
                        var harmony = new Harmony(HarmonyId);
                        harmony.Patch(timeChangeTarget, prefix: new HarmonyMethod(timeChangePrefix));
                        _timeGuardInstalled = true;
                        ForgeStatus.Log("[TBG HIDEOUT PIN] map time-change guard installed");
                    }
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG HIDEOUT PIN] nameplate pin patch install failed: {ex.Message}");
            }

            return Installed;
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

                // A hideout nameplate click must never reach the native map-click time change
                // (double-click can start triple-speed fast-forward). Suppress time change
                // for this click window; the map time-control buttons still work.
                _suppressMapTimeChangeUntilUtc = DateTime.UtcNow.AddMilliseconds(MapTimeChangeSuppressMs);

                if (tracker.CheckTracked(settlement))
                {
                    // Already pinned: keep native camera centering, never unpin here.
                    return true;
                }

                var pinned = HideoutPinService.TryPinSettlement(settlement, HideoutPinService.UiNameplateSource, out var pinDetail);
                if (!pinned)
                {
                    ForgeStatus.Log($"[TBG HIDEOUT PIN] nameplate pin failed; native camera move allowed: {pinDetail}");
                    return true;
                }

                // Pinned: skip the native camera jump for an untracked hideout nameplate.
                return false;
            }
            catch
            {
                return true;
            }
        }

        private static bool MapScreenHandleClickTimeChangePrefix()
        {
            return DateTime.UtcNow >= _suppressMapTimeChangeUntilUtc;
        }
    }
}
