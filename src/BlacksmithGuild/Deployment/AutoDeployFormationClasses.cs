using System;
using System.Collections;
using System.Collections.Generic;
using System.Reflection;
using BlacksmithGuild.DevTools;
using HarmonyLib;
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

        private static Harmony _harmony;
        private static bool _patchInstalled;
        private static bool _missingLogged;
        private static DateTime _nextAttemptUtc = DateTime.MinValue;
        private static object _pendingVm;
        private static object _lastProcessedVm;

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
            if (_lastProcessedVm != null && Mission.Current == null)
            {
                _lastProcessedVm = null;
            }

            var vm = _pendingVm;
            if (vm == null)
            {
                return;
            }

            _pendingVm = null;
            if (ReferenceEquals(vm, _lastProcessedVm))
            {
                return;
            }

            try
            {
                if (Mission.Current == null || Mission.Current.PlayerTeam == null)
                {
                    return;
                }

                if (!IsVmInitialized(vm))
                {
                    // Native Initialize has not completed yet; try again next tick.
                    _pendingVm = vm;
                    return;
                }

                _lastProcessedVm = vm;
                Apply(vm);
            }
            catch (Exception ex)
            {
                GuildLog.Info(
                    $"[TBG AUTO FORMATION] auto-assign failed: {ex.Message}",
                    showInGame: false);
            }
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
