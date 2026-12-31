using System;
using HarmonyLib;
using TaleWorlds.MountAndBlade;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Keeps the campaign and missions running when another application (browser, chat) has OS focus.
    ///
    /// Bannerlord ships a native option "Stop Game on Focus Lost" (BannerlordConfig.StopGameOnFocusLost).
    /// When it is true, the game reacts to focus loss by pausing the campaign map or opening the mission
    /// escape menu. While TBG is loaded with DevTools enabled and KeepGameRunningWhenUnfocused on
    /// (both default true), the mod holds that native option at false for the whole module life cycle:
    /// module load, initial screen, config changes, game/campaign load, mission entry, every focus
    /// change, every application tick, and shutdown. Native config saves are guarded so the temporary
    /// false value is never persisted to BannerlordConfig.txt. TBG never steals focus from the
    /// operator's apps.
    /// </summary>
    public static class FocusContinuityService
    {
        internal const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.focuscontinuity";
        internal static readonly Harmony Harmony = new Harmony(HarmonyId);

        private static bool _initialized;
        private static bool _originalCaptured;
        private static bool _originalStopGameOnFocusLost = BannerlordConfig.DefaultStopGameOnFocusLost;
        private static string _originalSource = "pending";
        private static bool _holdActive;
        private static DateTime _lastPollUtc = DateTime.MinValue;
        private static DateTime _lastEnforcedUtc = DateTime.MinValue;
        private static DateTime _lastFocusChangeUtc = DateTime.MinValue;
        private static DateTime _lastSaveGuardUtc = DateTime.MinValue;
        private static bool _lastFocusChangeGained = true;
        private static bool _saveGuardOriginalWritten;
        private static int _focusChangeEvents;
        private static int _focusLossEvents;
        private static int _focusLossEventsProtected;
        private static int _saveGuardWrites;
        private static int _lifecycleEnforcementCount;
        private static string _lastLifecycle = "none";

        /// <summary>True while the operator-facing switch is on (DevTools on + KeepGameRunningWhenUnfocused).</summary>
        public static bool Enabled => DevToolsConfig.DevToolsEnabled && DevToolsConfig.KeepGameRunningWhenUnfocused;

        /// <summary>True when the mod is initialized, enabled, and the native option is currently false.</summary>
        public static bool Active => _initialized && Enabled && !ReadNative();

        /// <summary>True when the service currently owns the held-false state for the native option.</summary>
        public static bool HoldActive => _holdActive;

        public static bool NativeStopGameOnFocusLost => ReadNative();

        public static bool OriginalStopGameOnFocusLost => _originalStopGameOnFocusLost;

        public static bool ScreenManagerHookInstalled => FocusContinuityPatches.ScreenManagerHookInstalled;

        public static bool SaveGuardHookInstalled => FocusContinuityPatches.SaveGuardHookInstalled;

        public static bool IsWindowFocusedHookInstalled => FocusContinuityPatches.IsWindowFocusedHookInstalled;

        public static bool MapFocusGuardHookInstalled => FocusContinuityPatches.MapFocusGuardHookInstalled;

        public static bool MissionEscapeFocusGuardHookInstalled => FocusContinuityPatches.MissionEscapeFocusGuardHookInstalled;

        public static bool MissionScreenFocusGuardHookInstalled => FocusContinuityPatches.MissionScreenFocusGuardHookInstalled;

        public static bool PatchesInstalled => FocusContinuityPatches.AllInstalled;

        public static void OnModuleLoad()
        {
            try
            {
                _originalStopGameOnFocusLost = CaptureOriginalStopGameOnFocusLost(out _originalSource);
                _originalCaptured = true;
                _initialized = true;
                _lastLifecycle = "OnSubModuleLoad";
                _lifecycleEnforcementCount++;
                FocusContinuityPatches.TryInstall(Harmony);
                ApplyIfNeeded(force: true);
                ForgeStatus.Log(
                    $"[TBG FOCUS] focus continuity init: enabled={Enabled.ToString().ToLowerInvariant()} " +
                    $"original={_originalStopGameOnFocusLost.ToString().ToLowerInvariant()} source={_originalSource} " +
                    $"patches={(PatchesInstalled ? "installed" : "pending")}");
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] focus continuity init failed: {ex.Message}");
            }
        }

        /// <summary>Re-enforces the hold at a named native life-cycle hook.</summary>
        public static void OnLifecycle(string phase)
        {
            try
            {
                if (!_initialized)
                {
                    return;
                }

                _lastLifecycle = string.IsNullOrEmpty(phase) ? "unknown" : phase;
                _lifecycleEnforcementCount++;
                if (!PatchesInstalled)
                {
                    FocusContinuityPatches.TryInstall(Harmony);
                }

                ApplyIfNeeded(force: true);
                DisplayCoexistenceService.OnLifecycle(phase);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] lifecycle '{phase}' enforcement failed: {ex.Message}");
            }
        }

        public static void OnModuleUnload()
        {
            try
            {
                _lastLifecycle = "OnSubModuleUnloaded";
                RestoreIfActive();
                FocusContinuityPatches.Uninstall(Harmony);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] unload restore failed: {ex.Message}");
            }
            finally
            {
                _initialized = false;
                _holdActive = false;
            }
        }

        public static void OnModuleDeactivated()
        {
            try
            {
                _lastLifecycle = "OnSubModuleDeactivated";
                _lifecycleEnforcementCount++;
                RestoreIfActive();
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] deactivate restore failed: {ex.Message}");
            }
        }

        public static void Poll(float deltaSeconds)
        {
            if (!_initialized)
            {
                return;
            }

            try
            {
                if (!PatchesInstalled)
                {
                    FocusContinuityPatches.TryInstall(Harmony);
                }

                _lastPollUtc = DateTime.UtcNow;
                ApplyIfNeeded(force: false);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] poll failed: {ex.Message}");
            }
        }

        public static void ApplyIfNeeded(bool force = false)
        {
            if (!_initialized)
            {
                return;
            }

            if (!Enabled)
            {
                RestoreIfActive();
                return;
            }

            var native = ReadNative();
            if (native)
            {
                WriteNative(false);
                _holdActive = true;
                _lastEnforcedUtc = DateTime.UtcNow;
                ForgeStatus.Log(
                    $"[TBG FOCUS] enforced: Bannerlord StopGameOnFocusLost=false " +
                    $"(original={_originalStopGameOnFocusLost.ToString().ToLowerInvariant()} " +
                    $"source={_originalSource} lifecycle={_lastLifecycle})");
            }
            else
            {
                if (!_holdActive)
                {
                    _holdActive = true;
                    ForgeStatus.Log(
                        $"[TBG FOCUS] active: Bannerlord StopGameOnFocusLost already false " +
                        $"(original={_originalStopGameOnFocusLost.ToString().ToLowerInvariant()})");
                }

                if (force)
                {
                    _lastEnforcedUtc = DateTime.UtcNow;
                }
            }
        }

        private static void RestoreIfActive()
        {
            if (!_holdActive)
            {
                return;
            }

            try
            {
                WriteNative(_originalStopGameOnFocusLost);
                _lastEnforcedUtc = DateTime.UtcNow;
                ForgeStatus.Log(
                    $"[TBG FOCUS] focus continuity off: restored Bannerlord StopGameOnFocusLost=" +
                    $"{(ReadNative() ? "true" : "false")}");
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] restore failed: {ex.Message}");
            }
            finally
            {
                _holdActive = false;
            }
        }

        internal static void OnGameWindowFocusChanging(bool focusGained)
        {
            if (!_initialized)
            {
                return;
            }

            try
            {
                _focusChangeEvents++;
                _lastFocusChangeUtc = DateTime.UtcNow;
                _lastFocusChangeGained = focusGained;
                if (!focusGained)
                {
                    _focusLossEvents++;
                }

                if (Enabled)
                {
                    // Force the native option off before ScreenManager routes this focus change
                    // to MapScreen / MissionScreen / the mission escape menu.
                    ApplyIfNeeded(force: true);
                    if (!focusGained && !ReadNative())
                    {
                        _focusLossEventsProtected++;
                    }
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] focus-change protection failed: {ex.Message}");
            }
        }

        internal static void OnGameWindowFocusChanged(bool focusGained)
        {
            if (!_initialized || !Enabled)
            {
                return;
            }

            try
            {
                ApplyIfNeeded(force: false);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] focus-change confirmation failed: {ex.Message}");
            }
        }

        internal static void OnBeforeNativeConfigSave()
        {
            if (!_initialized || !_holdActive || !Enabled)
            {
                return;
            }

            try
            {
                // BannerlordConfig.Save() serializes every property. Write the original value
                // during the save so the temporary hold is never persisted to the config file.
                WriteNative(_originalStopGameOnFocusLost);
                _saveGuardOriginalWritten = true;
                _saveGuardWrites++;
                _lastSaveGuardUtc = DateTime.UtcNow;
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] config save guard prefix failed: {ex.Message}");
            }
        }

        internal static void OnAfterNativeConfigSave()
        {
            if (!_saveGuardOriginalWritten)
            {
                return;
            }

            _saveGuardOriginalWritten = false;
            try
            {
                if (Enabled)
                {
                    WriteNative(false);
                    _holdActive = true;
                    _lastEnforcedUtc = DateTime.UtcNow;
                }
                else
                {
                    WriteNative(_originalStopGameOnFocusLost);
                    _holdActive = false;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] config save guard postfix failed: {ex.Message}");
            }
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

            var enabled = Enabled;
            var active = _initialized && enabled && !native;
                            var patchesInstalled = PatchesInstalled;
            var windowFocused = ReadWindowFocused();

            return "  \"focusContinuity\": {\n" +
                   $"    \"enabled\": {enabled.ToString().ToLowerInvariant()},\n" +
                   $"    \"initialized\": {_initialized.ToString().ToLowerInvariant()},\n" +
                   $"    \"active\": {active.ToString().ToLowerInvariant()},\n" +
                   $"    \"holdApplied\": {(_holdActive && enabled && _initialized).ToString().ToLowerInvariant()},\n" +
                   $"    \"stopGameOnFocusLost\": {native.ToString().ToLowerInvariant()},\n" +
                   $"    \"gameWindowFocused\": {windowFocused.ToString().ToLowerInvariant()},\n" +
                   $"    \"originalStopGameOnFocusLost\": {_originalStopGameOnFocusLost.ToString().ToLowerInvariant()},\n" +
                   $"    \"originalCaptured\": {_originalCaptured.ToString().ToLowerInvariant()},\n" +
                   $"    \"originalSource\": \"{Escape(_originalSource)}\",\n" +
                   $"    \"patchesInstalled\": {patchesInstalled.ToString().ToLowerInvariant()},\n" +
                   $"    \"screenManagerHookInstalled\": {ScreenManagerHookInstalled.ToString().ToLowerInvariant()},\n" +
                   $"    \"isWindowFocusedHookInstalled\": {IsWindowFocusedHookInstalled.ToString().ToLowerInvariant()},\n" +
                   $"    \"mapFocusGuardHookInstalled\": {MapFocusGuardHookInstalled.ToString().ToLowerInvariant()},\n" +
                   $"    \"missionEscapeFocusGuardHookInstalled\": {MissionEscapeFocusGuardHookInstalled.ToString().ToLowerInvariant()},\n" +
                   $"    \"missionScreenFocusGuardHookInstalled\": {MissionScreenFocusGuardHookInstalled.ToString().ToLowerInvariant()},\n" +
                   $"    \"saveGuardHookInstalled\": {SaveGuardHookInstalled.ToString().ToLowerInvariant()},\n" +
                   $"    \"lastLifecycle\": \"{Escape(_lastLifecycle)}\",\n" +
                   $"    \"lifecycleEnforcementCount\": {_lifecycleEnforcementCount},\n" +
                   $"    \"focusChangeEvents\": {_focusChangeEvents},\n" +
                   $"    \"focusLossEvents\": {_focusLossEvents},\n" +
                   $"    \"focusLossEventsProtected\": {_focusLossEventsProtected},\n" +
                   $"    \"saveGuardWrites\": {_saveGuardWrites},\n" +
                   $"    \"lastEnforcedAtUtc\": {FormatUtc(_lastEnforcedUtc)},\n" +
                   $"    \"lastPollAtUtc\": {FormatUtc(_lastPollUtc)},\n" +
                   $"    \"lastFocusChangeAtUtc\": {FormatUtc(_lastFocusChangeUtc)},\n" +
                   $"    \"lastFocusChangeFocusGained\": {_lastFocusChangeGained.ToString().ToLowerInvariant()},\n" +
                   $"    \"lastSaveGuardAtUtc\": {FormatUtc(_lastSaveGuardUtc)},\n" +
                   "    \"mechanism\": \"BannerlordConfig.StopGameOnFocusLost held false through module, screen, config, game, campaign, mission, focus-change, tick and shutdown life cycles; ScreenManager focus changes are guarded before native pause routing, focus-loss handlers on MapScreen and mission escape menu are suppressed, ScreenManager.IsWindowFocused reports active, MissionScreen.IsFocusLost stays false, and BannerlordConfig.Save persists the original value\"\n" +
                   "  },\n";
        }

        private static bool CaptureOriginalStopGameOnFocusLost(out string source)
        {
            try
            {
                var text = TaleWorlds.Engine.Utilities.LoadBannerlordConfigFile();
                if (!string.IsNullOrEmpty(text))
                {
                    foreach (var rawLine in text.Split('\n'))
                    {
                        var line = rawLine.Trim();
                        if (!line.StartsWith("StopGameOnFocusLost=", StringComparison.OrdinalIgnoreCase))
                        {
                            continue;
                        }

                        var value = line.Substring("StopGameOnFocusLost=".Length).Trim();
                        if (bool.TryParse(value, out var parsed))
                        {
                            source = "disk_config";
                            return parsed;
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] disk config read failed, using native fallback: {ex.Message}");
            }

            source = "native_fallback";
            return ReadNative();
        }

        private static string FormatUtc(DateTime value)
        {
            return value == DateTime.MinValue ? "null" : $"\"{value:o}\"";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");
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

        private static bool ReadWindowFocused()
        {
            try
            {
                var screenManagerType = HarmonyLib.AccessTools.TypeByName("TaleWorlds.ScreenSystem.ScreenManager");
                var property = screenManagerType == null
                    ? null
                    : screenManagerType.GetProperty(
                        "IsWindowFocused",
                        System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.Static);
                return property != null && (bool)property.GetValue(null, null);
            }
            catch
            {
                return false;
            }
        }

        private static void WriteNative(bool value)
        {
            BannerlordConfig.StopGameOnFocusLost = value;
        }
    }
}
