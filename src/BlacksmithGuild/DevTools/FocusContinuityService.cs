using System;
using TaleWorlds.MountAndBlade;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Keeps the campaign running when another application (browser, chat) has OS focus.
    ///
    /// Bannerlord ships a native option "Stop Game on Focus Lost" (BannerlordConfig.StopGameOnFocusLost).
    /// When it is true, the game reacts to focus loss by pausing the campaign and opening the pause menu.
    /// While TBG is loaded with DevTools enabled and KeepGameRunningWhenUnfocused on (both default true),
    /// the mod holds that native option at false. This also applies to manual play with the mod loaded.
    /// The native game then treats the window as allowed to keep running, so the campaign clock and the
    /// autonomous loop continue while the operator keeps real focus in another window. TBG never steals
    /// focus from the operator's apps.
    /// </summary>
    public static class FocusContinuityService
    {
        private static readonly TimeSpan PollInterval = TimeSpan.FromSeconds(1);
        private static bool _initialized;
        private static bool _originalStopGameOnFocusLost = true;
        private static bool _active;
        private static DateTime _lastPollUtc = DateTime.MinValue;

        /// <summary>True while the operator-facing switch is on (DevTools on + KeepGameRunningWhenUnfocused).</summary>
        public static bool Enabled => DevToolsConfig.DevToolsEnabled && DevToolsConfig.KeepGameRunningWhenUnfocused;

        /// <summary>True when the mod currently holds the native option off.</summary>
        public static bool Active => _active;

        public static bool NativeStopGameOnFocusLost => ReadNative();

        public static bool OriginalStopGameOnFocusLost => _originalStopGameOnFocusLost;

        public static void OnModuleLoad()
        {
            try
            {
                _originalStopGameOnFocusLost = ReadNative();
                _initialized = true;
                ApplyIfNeeded(force: true);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] focus continuity init failed: {ex.Message}");
            }
        }

        public static void Poll(float deltaSeconds)
        {
            if (!_initialized)
            {
                return;
            }

            var now = DateTime.UtcNow;
            if (now - _lastPollUtc < PollInterval)
            {
                return;
            }

            _lastPollUtc = now;
            try
            {
                ApplyIfNeeded(force: false);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] poll failed: {ex.Message}");
            }
        }

        public static void ApplyIfNeeded(bool force = false)
        {
            if (!DevToolsConfig.DevToolsEnabled)
            {
                RestoreIfActive();
                return;
            }

            if (!_initialized)
            {
                _originalStopGameOnFocusLost = ReadNative();
                _initialized = true;
            }

            var native = ReadNative();
            if (Enabled)
            {
                if (native)
                {
                    WriteNative(false);
                    _active = true;
                    ForgeStatus.Log(
                        "[TBG FOCUS] focus continuity active: Bannerlord StopGameOnFocusLost=false " +
                        $"(original={_originalStopGameOnFocusLost.ToString().ToLowerInvariant()}); campaign keeps running while other apps have focus");
                }
                else if (!_active)
                {
                    _active = true;
                    ForgeStatus.Log("[TBG FOCUS] focus continuity active: Bannerlord StopGameOnFocusLost already false");
                }
                else if (force)
                {
                    ForgeStatus.Log("[TBG FOCUS] focus continuity confirmed: Bannerlord StopGameOnFocusLost=false");
                }

                return;
            }

            RestoreIfActive();
        }

        private static void RestoreIfActive()
        {
            if (!_active)
            {
                return;
            }

            try
            {
                WriteNative(_originalStopGameOnFocusLost);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] restore failed: {ex.Message}");
            }

            _active = false;
            ForgeStatus.Log(
                $"[TBG FOCUS] focus continuity off: restored Bannerlord StopGameOnFocusLost=" +
                $"{_originalStopGameOnFocusLost.ToString().ToLowerInvariant()}");
        }

        /// <summary>JSON block for BlacksmithGuild_Status.json. Safe to call on every status flush.</summary>
        public static string BuildStatusJsonBlock()
        {
            bool native;
            try
            {
                native = ReadNative();
            }
            catch
            {
                native = true;
            }

            return "  \"focusContinuity\": {\n" +
                   $"    \"enabled\": {Enabled.ToString().ToLowerInvariant()},\n" +
                   $"    \"active\": {_active.ToString().ToLowerInvariant()},\n" +
                   $"    \"stopGameOnFocusLost\": {native.ToString().ToLowerInvariant()},\n" +
                   $"    \"originalStopGameOnFocusLost\": {_originalStopGameOnFocusLost.ToString().ToLowerInvariant()},\n" +
                   "    \"mechanism\": \"BannerlordConfig.StopGameOnFocusLost held false while TBG is loaded with DevTools enabled and KeepGameRunningWhenUnfocused is true\"\n" +
                   "  },\n";
        }

        private static bool ReadNative()
        {
            try
            {
                return BannerlordConfig.StopGameOnFocusLost;
            }
            catch
            {
                return true;
            }
        }

        private static void WriteNative(bool value)
        {
            BannerlordConfig.StopGameOnFocusLost = value;
        }
    }
}
