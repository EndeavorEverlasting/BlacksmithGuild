using System;
using HarmonyLib;
using SandBox.View.Map;
using TaleWorlds.InputSystem;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Stops the native campaign-map click from acting after an Alt+LeftClick or
    /// Ctrl+LeftClick teleport. MapScreen.HandleLeftMouseButtonClick starts normal
    /// travel (MapState.ProcessTravel) and changes time control (HandleClickTimeChange)
    /// when a left click lands on the map. The teleport hotkey uses the same left click,
    /// so the native click must be suppressed while Alt or Ctrl is held on the plain map,
    /// and until the click release has passed.
    /// </summary>
    public static class TeleportClickGuard
    {
        private const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.teleportclick";
        private static bool _clickHookInstalled;
        private static bool _releasedHookInstalled;
        private static bool _parleyHookInstalled;
        private static DateTime _suppressUntilUtc = DateTime.MinValue;

        public static bool Installed =>
            _clickHookInstalled && _releasedHookInstalled && _parleyHookInstalled;

        /// <summary>
        /// Arms suppression for the click that started the teleport, so a fast modifier
        /// release before the mouse release still cannot reach the native map click.
        /// </summary>
        public static void Arm()
        {
            _suppressUntilUtc = DateTime.UtcNow.AddSeconds(0.75);
            TryInstall();
        }

        public static bool ShouldSuppressNativeClick()
        {
            if (!string.Equals(GameSessionState.GetActiveStateName(), "MapState", StringComparison.Ordinal))
            {
                return false;
            }

            bool alt = Input.IsKeyDown(InputKey.LeftAlt) || Input.IsKeyDown(InputKey.RightAlt);
            bool ctrl = Input.IsKeyDown(InputKey.LeftControl) || Input.IsKeyDown(InputKey.RightControl);
            if (alt || ctrl)
            {
                return true;
            }

            return DateTime.UtcNow < _suppressUntilUtc;
        }

        public static bool TryInstall()
        {
            if (Installed)
            {
                return true;
            }

            try
            {
                var harmony = new Harmony(HarmonyId);
                _clickHookInstalled |= Patch(
                    harmony,
                    "HandleLeftMouseButtonClick",
                    nameof(HandleLeftMouseButtonClickPrefix));
                _releasedHookInstalled |= Patch(
                    harmony,
                    "IsMapClickReleased",
                    nameof(IsMapClickReleasedPrefix));
                _parleyHookInstalled |= Patch(
                    harmony,
                    "IsParleyClickReleased",
                    nameof(IsParleyClickReleasedPrefix));
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG TELEPORT] native click guard install failed: {ex.Message}");
            }

            if (Installed)
            {
                ForgeStatus.Log("[TBG TELEPORT] native click guard installed");
            }

            return Installed;
        }

        private static bool Patch(Harmony harmony, string targetName, string prefixName)
        {
            var target = AccessTools.Method(typeof(MapScreen), targetName);
            var prefix = AccessTools.Method(typeof(TeleportClickGuard), prefixName);
            if (target == null || prefix == null)
            {
                ForgeStatus.Log($"[TBG TELEPORT] native click guard target missing: {targetName}");
                return false;
            }

            harmony.Patch(target, prefix: new HarmonyMethod(prefix));
            return true;
        }

        private static bool HandleLeftMouseButtonClickPrefix()
        {
            return !ShouldSuppressNativeClick();
        }

        private static bool IsMapClickReleasedPrefix()
        {
            return !ShouldSuppressNativeClick();
        }

        private static bool IsParleyClickReleasedPrefix()
        {
            return !ShouldSuppressNativeClick();
        }
    }
}
