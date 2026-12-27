using System;
using System.Reflection;
using HarmonyLib;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Harmony guards for focus continuity. Focus loss must not make the game look inactive or
    /// open the pause menu while the operator keeps focus in another app:
    /// 1. ScreenManager.OnGameWindowFocusChange: hold the native option off before any screen handles focus.
    /// 2. ScreenManager.IsWindowFocused: report active while focus continuity is enabled.
    /// 3. MapScreen.OnFocusChangeOnGameWindow: skip the focus-loss pause-menu path.
    /// 4. MissionGauntletSingleplayerEscapeMenu.OnFocusChangeOnGameWindow: skip the focus-loss escape menu.
    /// 5. MissionScreen.OnFocusChangeOnGameWindow: keep IsFocusLost false after this service handles the event.
    /// 6. BannerlordConfig.Save: persist the original native value instead of the temporary hold.
    /// </summary>
    internal static class FocusContinuityPatches
    {
        private static bool _screenManagerHookInstalled;
        private static bool _saveGuardHookInstalled;
        private static bool _isWindowFocusedHookInstalled;
        private static bool _mapFocusGuardHookInstalled;
        private static bool _missionEscapeFocusGuardHookInstalled;
        private static bool _missionScreenFocusGuardHookInstalled;
        private static MethodInfo _setMissionScreenFocusLost;

        internal static bool ScreenManagerHookInstalled => _screenManagerHookInstalled;

        internal static bool SaveGuardHookInstalled => _saveGuardHookInstalled;

        internal static bool IsWindowFocusedHookInstalled => _isWindowFocusedHookInstalled;

        internal static bool MapFocusGuardHookInstalled => _mapFocusGuardHookInstalled;

        internal static bool MissionEscapeFocusGuardHookInstalled => _missionEscapeFocusGuardHookInstalled;

        internal static bool MissionScreenFocusGuardHookInstalled => _missionScreenFocusGuardHookInstalled;

        internal static bool AllInstalled =>
            _screenManagerHookInstalled &&
            _saveGuardHookInstalled &&
            _isWindowFocusedHookInstalled &&
            _mapFocusGuardHookInstalled &&
            _missionEscapeFocusGuardHookInstalled &&
            _missionScreenFocusGuardHookInstalled;

        internal static bool TryInstall(Harmony harmony)
        {
            if (harmony == null)
            {
                return false;
            }

            InstallSaveGuard(harmony);
            var screenManagerType = ResolveType(
                "TaleWorlds.ScreenSystem.ScreenManager",
                "TaleWorlds.ScreenSystem");
            InstallScreenManagerFocusHook(harmony, screenManagerType);
            InstallIsWindowFocusedHook(harmony, screenManagerType);
            InstallMapScreenFocusGuard(harmony);
            InstallMissionEscapeFocusGuard(harmony);
            InstallMissionScreenFocusGuard(harmony);
            return AllInstalled;
        }

        internal static void Uninstall(Harmony harmony)
        {
            if (harmony == null)
            {
                return;
            }

            try
            {
                harmony.UnpatchAll(FocusContinuityService.HarmonyId);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] patch uninstall failed: {ex.Message}");
            }
            finally
            {
                _screenManagerHookInstalled = false;
                _saveGuardHookInstalled = false;
                _isWindowFocusedHookInstalled = false;
                _mapFocusGuardHookInstalled = false;
                _missionEscapeFocusGuardHookInstalled = false;
                _missionScreenFocusGuardHookInstalled = false;
                _setMissionScreenFocusLost = null;
            }
        }

        private static void InstallSaveGuard(Harmony harmony)
        {
            if (_saveGuardHookInstalled)
            {
                return;
            }

            try
            {
                var target = AccessTools.Method(typeof(TaleWorlds.MountAndBlade.BannerlordConfig), "Save", Type.EmptyTypes);
                if (target != null)
                {
                    harmony.Patch(
                        target,
                        prefix: new HarmonyMethod(typeof(FocusContinuityPatches), nameof(BannerlordConfigSavePrefix)),
                        postfix: new HarmonyMethod(typeof(FocusContinuityPatches), nameof(BannerlordConfigSavePostfix)));
                    _saveGuardHookInstalled = true;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] BannerlordConfig.Save guard install failed: {ex.Message}");
            }
        }

        private static void InstallScreenManagerFocusHook(Harmony harmony, Type screenManagerType)
        {
            if (_screenManagerHookInstalled || screenManagerType == null)
            {
                return;
            }

            try
            {
                var target = AccessTools.Method(
                    screenManagerType,
                    "OnGameWindowFocusChange",
                    new[] { typeof(bool) });
                if (target != null)
                {
                    harmony.Patch(
                        target,
                        prefix: new HarmonyMethod(
                            typeof(FocusContinuityPatches),
                            nameof(ScreenManagerFocusChangePrefix)),
                        postfix: new HarmonyMethod(
                            typeof(FocusContinuityPatches),
                            nameof(ScreenManagerFocusChangePostfix)));
                    _screenManagerHookInstalled = true;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] ScreenManager focus hook install failed: {ex.Message}");
            }
        }

        private static void InstallIsWindowFocusedHook(Harmony harmony, Type screenManagerType)
        {
            if (_isWindowFocusedHookInstalled || screenManagerType == null)
            {
                return;
            }

            try
            {
                var target = AccessTools.Method(screenManagerType, "get_IsWindowFocused", Type.EmptyTypes);
                if (target != null)
                {
                    harmony.Patch(
                        target,
                        prefix: new HarmonyMethod(
                            typeof(FocusContinuityPatches),
                            nameof(ScreenManagerIsWindowFocusedPrefix)));
                    _isWindowFocusedHookInstalled = true;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] ScreenManager.IsWindowFocused hook install failed: {ex.Message}");
            }
        }

        private static void InstallMapScreenFocusGuard(Harmony harmony)
        {
            if (_mapFocusGuardHookInstalled)
            {
                return;
            }

            try
            {
                var mapScreenType = ResolveType("SandBox.View.Map.MapScreen", "SandBox.View");
                if (mapScreenType == null)
                {
                    return;
                }

                var target = AccessTools.Method(
                    mapScreenType,
                    "OnFocusChangeOnGameWindow",
                    new[] { typeof(bool) });
                if (target != null)
                {
                    harmony.Patch(
                        target,
                        prefix: new HarmonyMethod(
                            typeof(FocusContinuityPatches),
                            nameof(SuppressFocusLossScreenHandler)));
                    _mapFocusGuardHookInstalled = true;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] MapScreen focus guard install failed: {ex.Message}");
            }
        }

        private static void InstallMissionEscapeFocusGuard(Harmony harmony)
        {
            if (_missionEscapeFocusGuardHookInstalled)
            {
                return;
            }

            try
            {
                var escapeMenuType = ResolveType(
                    "TaleWorlds.MountAndBlade.GauntletUI.Mission.Singleplayer.MissionGauntletSingleplayerEscapeMenu",
                    "TaleWorlds.MountAndBlade.GauntletUI");
                if (escapeMenuType == null)
                {
                    return;
                }

                var target = AccessTools.Method(
                    escapeMenuType,
                    "OnFocusChangeOnGameWindow",
                    new[] { typeof(bool) });
                if (target != null)
                {
                    harmony.Patch(
                        target,
                        prefix: new HarmonyMethod(
                            typeof(FocusContinuityPatches),
                            nameof(SuppressFocusLossScreenHandler)));
                    _missionEscapeFocusGuardHookInstalled = true;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] mission escape-menu focus guard install failed: {ex.Message}");
            }
        }

        private static void InstallMissionScreenFocusGuard(Harmony harmony)
        {
            if (_missionScreenFocusGuardHookInstalled)
            {
                return;
            }

            try
            {
                var missionScreenType = ResolveType(
                    "TaleWorlds.MountAndBlade.View.Screens.MissionScreen",
                    "TaleWorlds.MountAndBlade.View");
                if (missionScreenType == null)
                {
                    return;
                }

                var target = AccessTools.Method(
                    missionScreenType,
                    "OnFocusChangeOnGameWindow",
                    new[] { typeof(bool) });
                if (target != null)
                {
                    _setMissionScreenFocusLost = AccessTools.PropertySetter(missionScreenType, "IsFocusLost");
                    harmony.Patch(
                        target,
                        postfix: new HarmonyMethod(
                            typeof(FocusContinuityPatches),
                            nameof(MissionScreenFocusPostfix)));
                    _missionScreenFocusGuardHookInstalled = true;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] MissionScreen focus guard install failed: {ex.Message}");
            }
        }

        private static Type ResolveType(string fullName, string assemblyName)
        {
            var type = AccessTools.TypeByName(fullName);
            if (type != null)
            {
                return type;
            }

            try
            {
                var assembly = Assembly.Load(assemblyName);
                return assembly == null ? null : assembly.GetType(fullName, throwOnError: false);
            }
            catch
            {
                return null;
            }
        }

        private static void ScreenManagerFocusChangePrefix(bool focusGained)
        {
            try
            {
                FocusContinuityService.OnGameWindowFocusChanging(focusGained);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] focus-change prefix error: {ex.Message}");
            }
        }

        private static void ScreenManagerFocusChangePostfix(bool focusGained)
        {
            try
            {
                FocusContinuityService.OnGameWindowFocusChanged(focusGained);
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] focus-change postfix error: {ex.Message}");
            }
        }

        private static bool ScreenManagerIsWindowFocusedPrefix(ref bool __result)
        {
            try
            {
                if (FocusContinuityService.Enabled)
                {
                    __result = true;
                    return false;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] IsWindowFocused prefix error: {ex.Message}");
            }

            return true;
        }

        /// <summary>
        /// Returning false for focus loss stops the native screen handler before it opens the
        /// escape menu or marks the screen as focus-lost. Focus gain still runs normally.
        /// </summary>
        private static bool SuppressFocusLossScreenHandler(bool __0)
        {
            try
            {
                if (!__0 && FocusContinuityService.Enabled)
                {
                    return false;
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] focus-loss screen guard error: {ex.Message}");
            }

            return true;
        }

        private static void MissionScreenFocusPostfix(object __instance, bool __0)
        {
            try
            {
                if (!__0 && FocusContinuityService.Enabled && _setMissionScreenFocusLost != null)
                {
                    _setMissionScreenFocusLost.Invoke(__instance, new object[] { false });
                }
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] MissionScreen focus postfix error: {ex.Message}");
            }
        }

        private static void BannerlordConfigSavePrefix()
        {
            try
            {
                FocusContinuityService.OnBeforeNativeConfigSave();
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] config-save prefix error: {ex.Message}");
            }
        }

        private static void BannerlordConfigSavePostfix()
        {
            try
            {
                FocusContinuityService.OnAfterNativeConfigSave();
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG FOCUS] config-save postfix error: {ex.Message}");
            }
        }
    }
}
