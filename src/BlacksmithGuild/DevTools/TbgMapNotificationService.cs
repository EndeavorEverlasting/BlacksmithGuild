using System;
using System.Collections;
using System.Collections.Generic;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.ViewModelCollection.Map.MapNotificationTypes;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.DevTools
{
    // Neutral map-notification style and sound; never reuse the birth icon or its sound.
    public static class TbgNotificationStyle
    {
        public const string DefaultIconStyle = "armycreation";
        public const string DefaultSoundEventPath = "event:/ui/notification/army_created";
    }

    /// <summary>
    /// Custom right-side map notification data. It is added straight to MBInformationManager
    /// (not to CampaignInformationManager._mapNotices), so it is never written into a save.
    /// </summary>
    public sealed class TbgMapNotification : InformationData
    {
        public string NotificationIdentifier { get; private set; }
        public CampaignVec2 MapPosition { get; private set; }
        public bool HasMapPosition { get; private set; }
        private readonly string _soundEventPath;

        public override TextObject TitleText { get; }

        public override string SoundEventPath => _soundEventPath;

        public TbgMapNotification(
            string title,
            string description,
            string notificationIdentifier,
            CampaignVec2? position,
            string soundEventPath)
            : base(new TextObject(description ?? string.Empty))
        {
            TitleText = new TextObject(title ?? "Blacksmith Guild");
            NotificationIdentifier = string.IsNullOrWhiteSpace(notificationIdentifier)
                ? TbgNotificationStyle.DefaultIconStyle
                : notificationIdentifier;
            if (position.HasValue)
            {
                MapPosition = position.Value;
                HasMapPosition = true;
            }

            _soundEventPath = string.IsNullOrWhiteSpace(soundEventPath)
                ? TbgNotificationStyle.DefaultSoundEventPath
                : soundEventPath;
        }
    }

    /// <summary>
    /// View model for the custom notification. The base class reads TitleText,
    /// DescriptionText and SoundId from the data object. Clicking the icon moves the
    /// camera to the saved map position when one exists.
    /// </summary>
    public sealed class TbgMapNotificationItemVM : MapNotificationItemBaseVM
    {
        public TbgMapNotificationItemVM(TbgMapNotification data)
            : base(data)
        {
            NotificationIdentifier = string.IsNullOrWhiteSpace(data?.NotificationIdentifier)
                ? TbgNotificationStyle.DefaultIconStyle
                : data.NotificationIdentifier;
            if (data != null && data.HasMapPosition)
            {
                _onInspect = () => FastMoveCameraToPosition?.Invoke(data.MapPosition);
            }
            else
            {
                _onInspect = () => { };
            }
        }
    }

    public static class TbgMapNotificationService
    {
        private const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.mapnotification";
        private const int MaxVisibleTbgNotifications = 6;
        private const double DuplicateWindowSeconds = 10.0;
        private static readonly object Sync = new object();
        private static readonly List<TbgMapNotification> Shown = new List<TbgMapNotification>();
        private static readonly Dictionary<string, DateTime> LastShownUtc =
            new Dictionary<string, DateTime>(StringComparer.Ordinal);
        private static object _activeVm;
        private static bool _patchInstalled;
        private static bool _missingLogged;
        private static DateTime _nextAttemptUtc = DateTime.MinValue;

        public static bool Installed => _patchInstalled;

        public static bool TryInstall()
        {
            if (_patchInstalled)
            {
                return true;
            }

            var now = DateTime.UtcNow;
            if (now < _nextAttemptUtc)
            {
                return false;
            }

            _nextAttemptUtc = now.AddSeconds(1.0);
            try
            {
                var vmType = AccessTools.TypeByName(
                    "TaleWorlds.CampaignSystem.ViewModelCollection.Map.MapNotificationVM");
                if (vmType == null)
                {
                    return false;
                }

                var populate = AccessTools.Method(vmType, "PopulateTypeDictionary", Type.EmptyTypes);
                if (populate == null)
                {
                    if (!_missingLogged)
                    {
                        DebugLogger.Test(
                            "[TBG NOTIFY] MapNotificationVM.PopulateTypeDictionary target missing; will retry",
                            showInGame: false);
                        _missingLogged = true;
                    }

                    return false;
                }

                var harmony = new Harmony(HarmonyId);
                harmony.Patch(
                    populate,
                    postfix: new HarmonyMethod(typeof(TbgMapNotificationService), nameof(PopulateTypeDictionaryPostfix)));
                _patchInstalled = true;
                DebugLogger.Test("[TBG NOTIFY] map notification VM hook installed.", showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG NOTIFY] map notification VM hook failed: " + ex.Message, showInGame: false);
            }

            return _patchInstalled;
        }

        private static void PopulateTypeDictionaryPostfix(object __instance)
        {
            try
            {
                if (__instance == null)
                {
                    return;
                }

                _activeVm = __instance;
                var register = AccessTools.Method(
                    __instance.GetType(),
                    "RegisterMapNotificationType",
                    new[] { typeof(Type), typeof(Type) });
                if (register == null)
                {
                    return;
                }

                register.Invoke(
                    __instance,
                    new object[] { typeof(TbgMapNotification), typeof(TbgMapNotificationItemVM) });
                DebugLogger.Test("[TBG NOTIFY] custom map notification type registered.", showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG NOTIFY] register custom notification failed: " + ex.Message, showInGame: false);
            }
        }

        public static bool Show(
            string title,
            string description,
            string iconStyle = TbgNotificationStyle.DefaultIconStyle,
            CampaignVec2? position = null,
            string soundEventPath = null)
        {
            try
            {
                if (Campaign.Current == null)
                {
                    return false;
                }

                TryInstall();
                if (!_patchInstalled)
                {
                    return false;
                }

                var now = DateTime.UtcNow;
                var key = (title ?? string.Empty) + "|" + (description ?? string.Empty);
                lock (Sync)
                {
                    if (LastShownUtc.TryGetValue(key, out var previous)
                        && (now - previous).TotalSeconds < DuplicateWindowSeconds)
                    {
                        return true;
                    }

                    LastShownUtc[key] = now;
                    if (LastShownUtc.Count > 200)
                    {
                        var stale = new List<string>();
                        foreach (var pair in LastShownUtc)
                        {
                            if ((now - pair.Value).TotalSeconds > 60.0)
                            {
                                stale.Add(pair.Key);
                            }
                        }

                        foreach (var staleKey in stale)
                        {
                            LastShownUtc.Remove(staleKey);
                        }
                    }
                }

                var notice = new TbgMapNotification(
                    title,
                    description,
                    iconStyle,
                    position,
                    soundEventPath);
                MBInformationManager.AddNotice(notice);
                lock (Sync)
                {
                    Shown.Add(notice);
                }

                TrimOldestTbgNotifications();
                DebugLogger.Test(
                    "[TBG NOTIFY] shown icon=" + (iconStyle ?? TbgNotificationStyle.DefaultIconStyle) + " title=" + (title ?? string.Empty)
                        + " description=" + (description ?? string.Empty),
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG NOTIFY] show map notification failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        public static string ClearMapNotifications(bool tbgOnly)
        {
            try
            {
                var vm = _activeVm;
                if (vm == null)
                {
                    lock (Sync)
                    {
                        Shown.Clear();
                    }

                    return "tbg.notifications: cleared 0 (map notification view is not active)";
                }

                if (!tbgOnly)
                {
                    CountVmNotifications(vm, out var total, out _);
                    var removeAll = AccessTools.Method(vm.GetType(), "RemoveAllNotifications");
                    if (removeAll == null)
                    {
                        return "tbg.notifications: clear failed (native RemoveAllNotifications missing)";
                    }

                    removeAll.Invoke(vm, null);
                    lock (Sync)
                    {
                        Shown.Clear();
                    }

                    DebugLogger.Test("[TBG NOTIFY] cleared all right-side notifications count=" + total, showInGame: false);
                    return "tbg.notifications: cleared " + total + " right-side map notification(s) (all).";
                }

                var itemsProp = vm.GetType().GetProperty("NotificationItems");
                var items = itemsProp?.GetValue(vm) as IEnumerable;
                var remove = AccessTools.Method(vm.GetType(), "RemoveNotificationItem");
                if (items == null || remove == null)
                {
                    return "tbg.notifications: clear failed (notification list unavailable)";
                }

                var toRemove = new List<object>();
                foreach (var item in items)
                {
                    if (item == null)
                    {
                        continue;
                    }

                    var data = item.GetType().GetProperty("Data")?.GetValue(item);
                    if (data is TbgMapNotification)
                    {
                        toRemove.Add(item);
                    }
                }

                var removed = 0;
                foreach (var item in toRemove)
                {
                    remove.Invoke(vm, new[] { item });
                    removed++;
                }

                lock (Sync)
                {
                    Shown.Clear();
                }

                DebugLogger.Test("[TBG NOTIFY] cleared TBG right-side notifications count=" + removed, showInGame: false);
                return "tbg.notifications: cleared " + removed + " TBG right-side map notification(s).";
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG NOTIFY] clear failed: " + ex.Message, showInGame: false);
                return "tbg.notifications: clear failed: " + ex.Message;
            }
        }

        public static string BuildStatus()
        {
            try
            {
                var vm = _activeVm;
                if (vm != null)
                {
                    CountVmNotifications(vm, out var total, out var tbg);
                    return "tbg.notifications: total=" + total + " tbg=" + tbg
                        + "; usage: tbg.notifications status | clear | clear tbg; hotkey Ctrl+Alt+U clears all";
                }
            }
            catch
            {
            }

            int tracked;
            lock (Sync)
            {
                tracked = Shown.Count;
            }

            return "tbg.notifications: total=unknown tbg=" + tracked
                + "; usage: tbg.notifications status | clear | clear tbg; hotkey Ctrl+Alt+U clears all";
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("notifications", "tbg")]
        public static string NotificationsNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0
                ? "status"
                : (arguments[0] ?? "status").Trim().ToLowerInvariant();
            if (action.Length == 0 || action == "status" || action == "help")
            {
                return BuildStatus();
            }

            if (action == "clear" || action == "clearall" || action == "clear_all" || action == "dismiss" || action == "clean")
            {
                var tbgOnly = arguments != null
                    && arguments.Count > 1
                    && string.Equals((arguments[1] ?? string.Empty).Trim(), "tbg", StringComparison.OrdinalIgnoreCase);
                return ClearMapNotifications(tbgOnly);
            }

            if (action == "clear_tbg" || action == "cleartbg")
            {
                return ClearMapNotifications(tbgOnly: true);
            }

            return "Usage: tbg.notifications [status|clear|clear tbg]";
        }

        private static void TrimOldestTbgNotifications()
        {
            var vm = _activeVm;
            if (vm == null)
            {
                lock (Sync)
                {
                    var overflow = Shown.Count - MaxVisibleTbgNotifications;
                    if (overflow > 0)
                    {
                        Shown.RemoveRange(0, overflow);
                    }
                }

                return;
            }

            while (true)
            {
                TbgMapNotification oldest;
                lock (Sync)
                {
                    if (Shown.Count <= MaxVisibleTbgNotifications)
                    {
                        return;
                    }

                    oldest = Shown[0];
                }

                if (!RemoveByData(vm, oldest))
                {
                    return;
                }

                lock (Sync)
                {
                    if (Shown.Count > 0 && ReferenceEquals(Shown[0], oldest))
                    {
                        Shown.RemoveAt(0);
                    }
                    else
                    {
                        Shown.Remove(oldest);
                    }
                }
            }
        }

        private static bool RemoveByData(object vm, TbgMapNotification target)
        {
            if (vm == null || target == null)
            {
                return false;
            }

            var itemsProp = vm.GetType().GetProperty("NotificationItems");
            var items = itemsProp?.GetValue(vm) as IEnumerable;
            var remove = AccessTools.Method(vm.GetType(), "RemoveNotificationItem");
            if (items == null || remove == null)
            {
                return false;
            }

            object match = null;
            foreach (var item in items)
            {
                if (item == null)
                {
                    continue;
                }

                var data = item.GetType().GetProperty("Data")?.GetValue(item);
                if (ReferenceEquals(data, target))
                {
                    match = item;
                    break;
                }
            }

            if (match == null)
            {
                return false;
            }

            remove.Invoke(vm, new[] { match });
            return true;
        }

        private static void CountVmNotifications(object vm, out int total, out int tbg)
        {
            total = 0;
            tbg = 0;
            var itemsProp = vm.GetType().GetProperty("NotificationItems");
            var items = itemsProp?.GetValue(vm) as IEnumerable;
            if (items == null)
            {
                return;
            }

            foreach (var item in items)
            {
                total++;
                if (item == null)
                {
                    continue;
                }

                var data = item.GetType().GetProperty("Data")?.GetValue(item);
                if (data is TbgMapNotification)
                {
                    tbg++;
                }
            }
        }
    }
}
