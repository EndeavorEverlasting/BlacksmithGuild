using System;
using System.Collections;
using System.Collections.Generic;
using System.Reflection;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using HarmonyLib;
using TaleWorlds.InputSystem;
using TaleWorlds.MountAndBlade;

namespace BlacksmithGuild.Deployment
{
    /// <summary>
    /// The deployment screen can start with the Infantry, Ranged and Cavalry formations unset
    /// (for example, when the player's army is mostly horse archers). The player must then open
    /// each empty formation dropdown and pick Infantry, Ranged and Cavalry before Ready unlocks.
    /// This postfix hooks OrderOfBattleVM.Initialize and drives the same native formation-class
    /// selector once per deployment, assigning missing Infantry, Ranged and Cavalry classes to the
    /// first empty unset formations. Existing formation classes are never changed.
    /// When the formation classes are complete and Ready is enabled, the mod presses Ready for the
    /// operator after a short settle delay (when BattleOrderAutomationEnabled is on), so the
    /// pre-battle configuration finishes and the battle begins at once.
    /// </summary>
    public static class AutoDeployFormationClasses
    {
        private const string HarmonyId =
            "com.endeavoreverlasting.blacksmithguild.autodeployformationclasses";

        private const string OrderOfBattleVmTypeName =
            "TaleWorlds.MountAndBlade.ViewModelCollection.OrderOfBattle.OrderOfBattleVM";

        private const int UnsetDeploymentClass = 0;
        private const int InfantryDeploymentClass = 1;
        private const int RangedDeploymentClass = 2;
        private const int CavalryDeploymentClass = 3;
        private const int HorseArcherDeploymentClass = 4;

        private static Harmony _harmony;
        private static bool _patchInstalled;
        private static bool _missingLogged;
        private static DateTime _nextAttemptUtc = DateTime.MinValue;
        private const int AutoReadyDelayMs = 750;

        private static object _pendingVm;
        private static object _lastProcessedVm;
        private static object _deploymentArrangedVm;
        private static object _autoReadyVm;
        private static DateTime _readySinceUtc = DateTime.MinValue;
        private static bool _ctrlAltEWasDown;

        public static bool Installed => _patchInstalled;

        public static bool TryInstall(bool force = false)
        {
            if (_patchInstalled)
            {
                return true;
            }

            // The order-of-battle VM assembly may not be loaded at module load.
            // Retry once per second from OnApplicationTick until the target exists.
            var now = DateTime.UtcNow;
            if (!force && now < _nextAttemptUtc)
            {
                return false;
            }

            _nextAttemptUtc = now.AddSeconds(1.0);
            try
            {
                var vmType = AccessTools.TypeByName(OrderOfBattleVmTypeName);
                var target = vmType == null ? null : AccessTools.Method(vmType, "Initialize");
                var postfix = AccessTools.Method(
                    typeof(AutoDeployFormationClasses),
                    nameof(InitializePostfix));
                if (target == null || postfix == null)
                {
                    if (!_missingLogged)
                    {
                        _missingLogged = true;
                        ForgeStatus.Log(
                            "[TBG AUTO FORMATION] OrderOfBattleVM.Initialize not found yet; will retry");
                    }

                    return false;
                }

                _harmony = _harmony ?? new Harmony(HarmonyId);
                _harmony.Patch(target, postfix: new HarmonyMethod(postfix));
                _patchInstalled = true;
                ForgeStatus.Log("[TBG AUTO FORMATION] OrderOfBattleVM.Initialize patch installed");
                return true;
            }
            catch (Exception ex)
            {
                ForgeStatus.Log($"[TBG AUTO FORMATION] patch install failed: {ex.Message}");
            }

            return _patchInstalled;
        }

        private static void InitializePostfix(object __instance)
        {
            if (__instance != null)
            {
                _pendingVm = __instance;
            }
        }

        /// <summary>
        /// Runs on the application tick after a deployment screen initializes, so the native
        /// selectors are fully built before their class-change callbacks are invoked.
        /// </summary>
        public static void Poll()
        {
            if (Mission.Current == null)
            {
                _lastProcessedVm = null;
                _deploymentArrangedVm = null;
                _autoReadyVm = null;
                _readySinceUtc = DateTime.MinValue;
                _ctrlAltEWasDown = false;
                _pendingVm = null;
                return;
            }

            var vm = _pendingVm;
            if (vm != null)
            {
                _pendingVm = null;
                if (!ReferenceEquals(vm, _lastProcessedVm))
                {
                    try
                    {
                        if (Mission.Current.PlayerTeam != null)
                        {
                            if (!IsVmInitialized(vm))
                            {
                                // Native Initialize has not completed yet; try again next tick.
                                _pendingVm = vm;
                            }
                            else
                            {
                                _lastProcessedVm = vm;
                                Apply(vm);
                            }
                        }
                    }
                    catch (Exception ex)
                    {
                        GuildLog.Info(
                            $"[TBG AUTO FORMATION] auto-assign failed: {ex.Message}",
                            showInGame: false);
                    }
                }
            }

            if (_lastProcessedVm != null)
            {
                EnsureDeploymentArrangements(_lastProcessedVm);
                PollDeploymentReadyHotkey(_lastProcessedVm);
                PollAutoReady(_lastProcessedVm);
            }
        }

        /// <summary>
        /// Applies the per-type battle formations (Cavalry Skein, Ranged/HorseArcher Loose,
        /// Infantry ShieldWall) on the deployment screen before Ready is pressed.
        /// </summary>
        private static void EnsureDeploymentArrangements(object vm)
        {
            if (!DevToolsConfig.BattleOrderAutomationEnabled
                || ReferenceEquals(vm, _deploymentArrangedVm))
            {
                return;
            }

            try
            {
                if (Mission.Current == null || Mission.Current.PlayerTeam == null)
                {
                    return;
                }

                var summary = BattleOrderService.ApplyDeploymentArrangementsForMission();
                if (string.IsNullOrEmpty(summary))
                {
                    return;
                }

                _deploymentArrangedVm = vm;
                BattleOrderService.NoteOrderIssued(
                    "deployment_configured_before_ready; arrangements " + summary);
                GuildLog.Info(
                    "[TBG DEPLOY] pre-battle arrangements set: " + summary,
                    showInGame: false);
            }
            catch (Exception ex)
            {
                GuildLog.Info(
                    $"[TBG DEPLOY] pre-battle arrangement failed: {ex.Message}",
                    showInGame: false);
            }
        }

        /// <summary>
        /// Once the pre-battle deployment configuration is complete (formation classes assigned
        /// and Ready enabled), press the native Ready action automatically after a short settle
        /// delay so the battle begins without a manual press. Controlled by BattleOrderAutomationEnabled.
        /// </summary>
        private static void PollAutoReady(object vm)
        {
            if (!DevToolsConfig.BattleOrderAutomationEnabled || ReferenceEquals(vm, _autoReadyVm))
            {
                _readySinceUtc = DateTime.MinValue;
                return;
            }

            try
            {
                if (!GetBoolProperty(vm, "CanStartMission"))
                {
                    _readySinceUtc = DateTime.MinValue;
                    return;
                }

                if (_readySinceUtc == DateTime.MinValue)
                {
                    _readySinceUtc = DateTime.UtcNow;
                    return;
                }

                if ((DateTime.UtcNow - _readySinceUtc).TotalMilliseconds < AutoReadyDelayMs)
                {
                    return;
                }

                if (!GetBoolProperty(vm, "CanStartMission"))
                {
                    _readySinceUtc = DateTime.MinValue;
                    return;
                }

                var method = FindMethod(vm.GetType(), "ExecuteBeginMission");
                if (method == null || method.GetParameters().Length != 0)
                {
                    _readySinceUtc = DateTime.MinValue;
                    return;
                }

                method.Invoke(vm, null);
                _autoReadyVm = vm;
                _readySinceUtc = DateTime.MinValue;
                BattleOrderService.NoteOrderIssued("auto_ready; deployment configuration complete");
                GuildLog.Info("[TBG DEPLOY] auto-ready pressed deployment Ready.", showInGame: false);
            }
            catch (Exception ex)
            {
                _readySinceUtc = DateTime.MinValue;
                GuildLog.Info($"[TBG DEPLOY] auto-ready failed: {ex.Message}", showInGame: false);
            }
        }

        /// <summary>
        /// Ctrl+Alt+E on the deployment screen invokes the same Ready action as the native
        /// button (OrderOfBattleVM.ExecuteBeginMission) when Ready is enabled.
        /// </summary>
        private static void PollDeploymentReadyHotkey(object vm)
        {
            try
            {
                bool ctrl = Input.IsKeyDown(InputKey.LeftControl) || Input.IsKeyDown(InputKey.RightControl);
                bool alt = Input.IsKeyDown(InputKey.LeftAlt) || Input.IsKeyDown(InputKey.RightAlt);
                bool down = Input.IsKeyDown(InputKey.E);
                bool fired = ctrl && alt && down && !_ctrlAltEWasDown;
                _ctrlAltEWasDown = ctrl && alt && down;
                if (!fired)
                {
                    return;
                }

                if (!GetBoolProperty(vm, "CanStartMission"))
                {
                    InGameNotice.Fail(ModDisplay.CompactLine("Ctrl+Alt+E", "Ready is locked; finish formation classes first."));
                    return;
                }

                var method = FindMethod(vm.GetType(), "ExecuteBeginMission");
                if (method == null || method.GetParameters().Length != 0)
                {
                    InGameNotice.Fail(ModDisplay.CompactLine("Ctrl+Alt+E", "Ready action was not found."));
                    return;
                }

                method.Invoke(vm, null);
                GuildLog.Info("[TBG DEPLOY] Ctrl+Alt+E pressed deployment Ready.", showInGame: false);
            }
            catch (Exception ex)
            {
                _ctrlAltEWasDown = false;
                GuildLog.Info($"[TBG DEPLOY] ready hotkey failed: {ex.Message}", showInGame: false);
                InGameNotice.Fail(ModDisplay.CompactLine("Ctrl+Alt+E", ex.Message));
            }
        }

        private static MethodInfo FindMethod(Type type, string name)
        {
            for (var current = type; current != null; current = current.BaseType)
            {
                var method = current.GetMethod(
                    name,
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
                if (method != null)
                {
                    return method;
                }
            }

            return null;
        }

        private static bool IsVmInitialized(object vm)
        {
            var field = FindField(vm.GetType(), "_isInitialized");
            if (field == null)
            {
                return true;
            }

            var value = field.GetValue(vm);
            return value is bool initialized && initialized;
        }

        private static void Apply(object vm)
        {
            var formationsField = FindField(vm.GetType(), "_allFormations");
            var formations = formationsField?.GetValue(vm) as IEnumerable;
            if (formations == null)
            {
                return;
            }

            var items = new List<object>();
            foreach (var item in formations)
            {
                if (item != null)
                {
                    items.Add(item);
                }
            }

            if (items.Count == 0)
            {
                return;
            }

            var existingClasses = new HashSet<int>();
            var emptyUnsetItems = new List<object>();
            foreach (var item in items)
            {
                var classInt = GetIntProperty(item, "OrderOfBattleFormationClassInt");
                existingClasses.Add(classInt);

                var formation = GetProperty(item, "Formation");
                var unitCount = formation == null ? 0 : GetIntProperty(formation, "CountOfUnits");
                var hasFormation = GetBoolProperty(item, "HasFormation");
                if (formation != null
                    && classInt == UnsetDeploymentClass
                    && unitCount == 0
                    && !hasFormation)
                {
                    emptyUnsetItems.Add(item);
                }
            }

            var desiredClasses = new[]
            {
                InfantryDeploymentClass,
                RangedDeploymentClass,
                CavalryDeploymentClass,
                HorseArcherDeploymentClass,
            };

            var assigned = 0;
            var nextEmptyIndex = 0;
            foreach (var desiredClass in desiredClasses)
            {
                if (HasFormationClass(existingClasses, desiredClass))
                {
                    continue;
                }

                var itemAssigned = false;
                while (nextEmptyIndex < emptyUnsetItems.Count)
                {
                    var candidate = emptyUnsetItems[nextEmptyIndex];
                    nextEmptyIndex++;
                    if (TryAssignClass(candidate, desiredClass))
                    {
                        existingClasses.Add(desiredClass);
                        assigned++;
                        itemAssigned = true;
                        break;
                    }
                }

                if (!itemAssigned && nextEmptyIndex >= emptyUnsetItems.Count)
                {
                    break;
                }
            }

            if (assigned > 0)
            {
                GuildLog.Info(
                    $"[TBG AUTO FORMATION] assigned {assigned} formation class(es) at battle deployment.",
                    showInGame: false);
            }
        }

        private static bool HasFormationClass(HashSet<int> existingClasses, int desiredClass)
        {
            switch (desiredClass)
            {
                case InfantryDeploymentClass:
                    return existingClasses.Contains(InfantryDeploymentClass)
                        || existingClasses.Contains(5); // InfantryAndRanged
                case RangedDeploymentClass:
                    return existingClasses.Contains(RangedDeploymentClass)
                        || existingClasses.Contains(5); // InfantryAndRanged
                case CavalryDeploymentClass:
                    return existingClasses.Contains(CavalryDeploymentClass)
                        || existingClasses.Contains(6); // CavalryAndHorseArcher
                case HorseArcherDeploymentClass:
                    return existingClasses.Contains(HorseArcherDeploymentClass)
                        || existingClasses.Contains(6); // CavalryAndHorseArcher
                default:
                    return existingClasses.Contains(desiredClass);
            }
        }

        private static bool TryAssignClass(object formationItem, int desiredClass)
        {
            var selector = GetProperty(formationItem, "FormationClassSelector");
            if (selector == null)
            {
                return false;
            }

            var itemList = GetProperty(selector, "ItemList") as IEnumerable;
            if (itemList == null)
            {
                return false;
            }

            var targetIndex = -1;
            var index = 0;
            foreach (var option in itemList)
            {
                if (option != null && GetSelectorOptionClass(option) == desiredClass)
                {
                    targetIndex = index;
                    break;
                }

                index++;
            }

            if (targetIndex < 0)
            {
                return false;
            }

            var selectedIndexProperty = FindProperty(selector.GetType(), "SelectedIndex");
            if (selectedIndexProperty == null || !selectedIndexProperty.CanWrite)
            {
                return false;
            }

            var currentIndex = Convert.ToInt32(selectedIndexProperty.GetValue(selector, null));
            if (currentIndex != targetIndex)
            {
                // Setting SelectedIndex invokes SelectorVM's change callback, which is the same
                // path the deployment dropdown uses (OrderOfBattleFormationItemVM.OnClassChanged
                // -> OrderOfBattleVM.OnFormationClassChanged -> native troop transfer).
                selectedIndexProperty.SetValue(selector, targetIndex, null);
            }

            return GetIntProperty(formationItem, "OrderOfBattleFormationClassInt") == desiredClass;
        }

        private static int GetSelectorOptionClass(object option)
        {
            var field = FindField(option.GetType(), "FormationClass");
            if (field != null)
            {
                return Convert.ToInt32(field.GetValue(option));
            }

            return GetIntProperty(option, "FormationClassInt");
        }

        private static object GetProperty(object instance, string name)
        {
            var property = FindProperty(instance.GetType(), name);
            return property?.GetValue(instance, null);
        }

        private static int GetIntProperty(object instance, string name)
        {
            var value = GetProperty(instance, name);
            return value == null ? 0 : Convert.ToInt32(value);
        }

        private static bool GetBoolProperty(object instance, string name)
        {
            var value = GetProperty(instance, name);
            return value is bool flag && flag;
        }

        private static PropertyInfo FindProperty(Type type, string name)
        {
            for (var current = type; current != null; current = current.BaseType)
            {
                var property = current.GetProperty(
                    name,
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
                if (property != null)
                {
                    return property;
                }
            }

            return null;
        }

        private static FieldInfo FindField(Type type, string name)
        {
            for (var current = type; current != null; current = current.BaseType)
            {
                var field = current.GetField(
                    name,
                    BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
                if (field != null)
                {
                    return field;
                }
            }

            return null;
        }
    }
}
