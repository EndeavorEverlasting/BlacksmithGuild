using System;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.ViewModelCollection.Map.MapNotificationTypes;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.DevTools
{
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
                ? "armycreation"
                : notificationIdentifier;
            if (position.HasValue)
            {
                MapPosition = position.Value;
                HasMapPosition = true;
            }

            _soundEventPath = string.IsNullOrWhiteSpace(soundEventPath)
                ? "event:/ui/notification/child_born"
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
                ? "armycreation"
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
            string iconStyle = "newborn",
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

                MBInformationManager.AddNotice(new TbgMapNotification(
                    title,
                    description,
                    iconStyle,
                    position,
                    soundEventPath));
                DebugLogger.Test(
                    "[TBG NOTIFY] shown icon=" + (iconStyle ?? "newborn") + " title=" + (title ?? string.Empty)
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
    }
}
