using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    public enum AutoTravelConsentDecision
    {
        Approved,
        AwaitingOperator,
        Declined,
        Disabled
    }

    /// <summary>
    /// Shared gate for every autonomous auto-travel request.
    /// Natural map traversal belongs to the operator. The mod may auto-travel only when:
    ///   1. the auto-travel setting is explicitly on (default off), and
    ///   2. the operator answers YES in the center-screen trait-style inquiry for this trip.
    /// Decline or a disabled setting leaves travel to the operator and no main-party move starts.
    /// Toggle: tbg.auto_travel on|off|toggle|status or Smithing.cmd auto-travel on|off|toggle|status.
    /// Report fields are embedded in the loop, war response and auto-travel reports.
    /// </summary>
    public static class AutoTravelConsentService
    {
        public const string Schema = "tbg.auto-travel/v1";
        public const string FileName = "BlacksmithGuild_AutoTravel.json";
        public const string NativeConsoleCommand = "auto_travel";
        public const string PromptTitle = "Auto-Travel?";
        public const string PromptSound = "event:/ui/notification/trait_change";
        public const int PromptTimeoutMs = 90000;
        public const int ResolvedDecisionTtlMs = 10000;

        private static readonly string SettingPath = Path.Combine(BasePath.Name, FileName);
        private static readonly Regex EnabledRegex = new Regex("\"enabled\"\\s*:\\s*(true|false)", RegexOptions.Compiled | RegexOptions.IgnoreCase);

        private static bool _enabledLoaded;
        private static bool _enabled = false;
        private static DateTime _lastSettingCheckUtc = DateTime.MinValue;
        private static DateTime _lastSettingWriteUtc = DateTime.MinValue;

        private static bool _pendingActive;
        private static Settlement _pendingTarget;
        private static string _pendingTargetName;
        private static string _pendingCaller;
        private static bool _pendingCritical;
        private static DateTime _pendingShownUtc = DateTime.MinValue;
        private static DateTime _pendingTimeoutUtc = DateTime.MinValue;
        private static bool? _resolvedApproved;
        private static string _resolvedSource;
        private static DateTime _resolvedUtc = DateTime.MinValue;
        private static bool _suppressCallback;

        private static string _lastDecision = "none";
        private static string _lastDetail = "no auto-travel request yet";
        private static string _lastTarget;
        private static string _lastCaller;
        private static DateTime _lastDecisionUtc = DateTime.MinValue;
        private static int _promptCount;
        private static int _approvedCount;
        private static int _declinedCount;
        private static int _disabledCount;

        public static bool Enabled
        {
            get
            {
                EnsureSettingLoaded();
                return _enabled;
            }
        }

        public static bool HasPendingInquiry => _pendingActive;
        public static string PendingTargetName => _pendingTargetName;
        public static string PendingCaller => _pendingCaller;
        public static string SettingPathName => SettingPath;

        public static bool AnswerPendingInquiry(bool approve, string source)
        {
            if (!_pendingActive)
            {
                return false;
            }

            _resolvedApproved = approve;
            _resolvedSource = string.IsNullOrWhiteSpace(source) ? "hotkey" : source;
            _resolvedUtc = DateTime.UtcNow;
            _pendingActive = false;
            DismissInquirySafe();
            DebugLogger.Test(
                "[TBG AUTOTRAVEL] operator answered inquiry choice=" + (approve ? "yes" : "no")
                    + " source=" + _resolvedSource + " target=" + (_pendingTargetName ?? "unknown"),
                showInGame: false);
            return true;
        }

        public static AutoTravelConsentDecision RequestAutoTravel(
            Settlement target,
            string caller,
            bool criticalEmergency,
            out string detail)
        {
            detail = null;
            EnsureSettingLoaded();
            var callerKey = string.IsNullOrWhiteSpace(caller) ? "unknown" : caller.Trim();
            var targetName = SafeSettlementName(target);
            if (target == null)
            {
                detail = "no auto-travel target";
                RecordDecision("declined", detail, callerKey, targetName);
                return AutoTravelConsentDecision.Declined;
            }

            if (!_enabled)
            {
                _disabledCount++;
                detail = "auto-travel setting is off; traverse the map naturally";
                RecordDecision("disabled", detail, callerKey, targetName);
                return AutoTravelConsentDecision.Disabled;
            }

            var now = DateTime.UtcNow;
            if (_resolvedApproved.HasValue && IsSameRequest(target, targetName, callerKey))
            {
                if ((now - _resolvedUtc).TotalMilliseconds <= ResolvedDecisionTtlMs)
                {
                    var approved = _resolvedApproved.Value;
                    var source = _resolvedSource ?? "inquiry";
                    var targetLabel = _pendingTargetName ?? targetName;
                    ClearPendingState();
                    if (approved)
                    {
                        _approvedCount++;
                        detail = "operator approved auto-travel to " + targetLabel + " (" + source + ")";
                        RecordDecision("approved", detail, callerKey, targetLabel);
                        return AutoTravelConsentDecision.Approved;
                    }

                    _declinedCount++;
                    detail = "operator declined auto-travel to " + targetLabel + " (" + source + "); traverse the map naturally";
                    RecordDecision("declined", detail, callerKey, targetLabel);
                    return AutoTravelConsentDecision.Declined;
                }

                ClearPendingState();
            }

            if (_pendingActive)
            {
                if (IsSameRequest(target, targetName, callerKey))
                {
                    detail = "waiting for operator auto-travel choice for " + (_pendingTargetName ?? targetName);
                    return AutoTravelConsentDecision.AwaitingOperator;
                }

                detail = "waiting for operator answer to another auto-travel choice for "
                    + (_pendingTargetName ?? "unknown") + "; retry after that choice";
                return AutoTravelConsentDecision.AwaitingOperator;
            }

            if (PartyRescueService.HasPendingInquiry)
            {
                detail = "waiting for operator answer to the rescue choice before asking about auto-travel";
                return AutoTravelConsentDecision.AwaitingOperator;
            }

            _pendingActive = true;
            _pendingTarget = target;
            _pendingTargetName = targetName;
            _pendingCaller = callerKey;
            _pendingCritical = criticalEmergency;
            _pendingShownUtc = now;
            _pendingTimeoutUtc = now.AddMilliseconds(PromptTimeoutMs);
            _resolvedApproved = null;
            _resolvedSource = null;
            _resolvedUtc = DateTime.MinValue;
            _promptCount++;
            _lastTarget = targetName;
            _lastCaller = callerKey;
            _lastDecision = "awaiting_operator";
            _lastDetail = "center-screen auto-travel choice pending for " + targetName;
            _lastDecisionUtc = now;

            var shown = ShowInquiry(target, targetName, callerKey, criticalEmergency);
            if (shown)
            {
                detail = "waiting for operator auto-travel choice for " + targetName;
                DebugLogger.Test(
                    "[TBG AUTOTRAVEL] center inquiry shown target=" + targetName
                        + " caller=" + callerKey + " critical=" + (criticalEmergency ? "true" : "false"),
                    showInGame: false);
                GranularActivityService.RouteStep(
                    "auto_travel_prompt",
                    "center auto-travel choice shown for " + targetName + " caller=" + callerKey
                        + (criticalEmergency ? " critical emergency" : string.Empty),
                    targetName,
                    "settlement",
                    callerKey);
                return AutoTravelConsentDecision.AwaitingOperator;
            }

            _pendingActive = false;
            _pendingTarget = null;
            _pendingTargetName = null;
            _pendingCaller = null;
            _declinedCount++;
            detail = "auto-travel choice could not be shown; traverse the map naturally";
            RecordDecision("declined", detail, callerKey, targetName);
            return AutoTravelConsentDecision.Declined;
        }

        public static void CancelPending(string caller, string reason)
        {
            if (!_pendingActive && !_resolvedApproved.HasValue)
            {
                return;
            }

            var callerKey = string.IsNullOrWhiteSpace(caller) ? null : caller.Trim();
            if (callerKey != null
                && !string.Equals(_pendingCaller, callerKey, StringComparison.OrdinalIgnoreCase))
            {
                return;
            }

            var targetName = _pendingTargetName;
            var pendingCaller = _pendingCaller ?? "unknown";
            var wasPending = _pendingActive;
            ClearPendingState();
            if (wasPending)
            {
                DismissInquirySafe();
                RecordDecision("cancelled", string.IsNullOrWhiteSpace(reason) ? "auto-travel choice cancelled" : reason, pendingCaller, targetName);
                DebugLogger.Test("[TBG AUTOTRAVEL] pending choice cancelled caller=" + pendingCaller + " reason=" + reason, showInGame: false);
            }
        }

        public static void OnRealtimeTick()
        {
            EnsureSettingLoaded();
            var now = DateTime.UtcNow;
            if (_pendingActive)
            {
                var timedOut = now >= _pendingTimeoutUtc;
                var campaignGone = Campaign.Current == null || GameSessionState.IsMissionActiveForTrace();
                if (timedOut || campaignGone)
                {
                    var targetName = _pendingTargetName;
                    var caller = _pendingCaller ?? "unknown";
                    _pendingActive = false;
                    _resolvedApproved = false;
                    _resolvedSource = timedOut ? "timeout" : "context_lost";
                    _resolvedUtc = now;
                    DismissInquirySafe();
                    _declinedCount++;
                    RecordDecision(
                        "declined",
                        (timedOut ? "auto-travel choice timed out" : "auto-travel choice cancelled by context change")
                            + "; traverse the map naturally",
                        caller,
                        targetName);
                    DebugLogger.Test(
                        "[TBG AUTOTRAVEL] prompt resolved without approval (" + _resolvedSource + ") target="
                            + (targetName ?? "unknown"),
                        showInGame: false);
                }
            }
            else if (_resolvedApproved.HasValue && (now - _resolvedUtc).TotalMilliseconds > ResolvedDecisionTtlMs)
            {
                ClearPendingState();
            }
        }

        public static string ExecuteCommand(string action)
        {
            var value = (action ?? string.Empty).Trim().ToLowerInvariant();
            if (value.Length == 0 || value == "status")
            {
                return "tbg.auto_travel: " + (Enabled ? "on" : "off")
                    + " (default off); center prompt required before any auto-travel"
                    + (HasPendingInquiry ? "; pending choice for " + PendingTargetName : string.Empty)
                    + "; last=" + _lastDecision + " (" + (_lastDetail ?? string.Empty) + ")";
            }

            if (value == "on" || value == "yes" || value == "true" || value == "1" || value == "enable")
            {
                return SetEnabled(true, out var onError)
                    ? "tbg.auto_travel: on (auto-travel still requires an affirmative center-screen answer)"
                    : "tbg.auto_travel: failed: " + onError;
            }

            if (value == "off" || value == "no" || value == "false" || value == "0" || value == "disable")
            {
                CancelPending(null, "auto-travel setting turned off");
                return SetEnabled(false, out var offError)
                    ? "tbg.auto_travel: off (all travel is natural/operator-driven)"
                    : "tbg.auto_travel: failed: " + offError;
            }

            if (value == "toggle")
            {
                var next = !Enabled;
                if (!next)
                {
                    CancelPending(null, "auto-travel setting turned off");
                }

                return SetEnabled(next, out var toggleError)
                    ? "tbg.auto_travel: " + (next ? "on" : "off")
                    : "tbg.auto_travel: failed: " + toggleError;
            }

            return "Usage: tbg.auto_travel [on|off|toggle|status]";
        }

        [CommandLineFunctionality.CommandLineArgumentFunction(NativeConsoleCommand, "tbg")]
        public static string AutoTravelNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0 ? "status" : arguments[0];
            return ExecuteCommand(action);
        }

        public static bool SetEnabled(bool enabled, out string error)
        {
            error = null;
            try
            {
                var dir = Path.GetDirectoryName(SettingPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                var json =
                    "{\n" +
                    "  \"schema\": \"" + Schema + "\",\n" +
                    "  \"enabled\": " + (enabled ? "true" : "false") + ",\n" +
                    "  \"updatedUtc\": \"" + DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture) + "\"\n" +
                    "}\n";
                File.WriteAllText(SettingPath, json, new UTF8Encoding(false));
                _enabled = enabled;
                _enabledLoaded = true;
                _lastSettingWriteUtc = File.GetLastWriteTimeUtc(SettingPath);
                _lastSettingCheckUtc = DateTime.UtcNow;
                return true;
            }
            catch (Exception ex)
            {
                error = ex.Message;
                return false;
            }
        }

        public static string BuildReportJson()
        {
            return "{\"enabled\": " + (Enabled ? "true" : "false")
                + ", \"defaultEnabled\": false"
                + ", \"settingFile\": " + J(FileName)
                + ", \"promptSurface\": \"center_screen_multi_selection_inquiry\""
                + ", \"promptSound\": " + J(PromptSound)
                + ", \"promptTitle\": " + J(PromptTitle)
                + ", \"hotkeys\": \"Y=auto-travel,N=traverse naturally\""
                + ", \"pending\": " + (HasPendingInquiry ? "true" : "false")
                + ", \"pendingTarget\": " + J(_pendingTargetName)
                + ", \"pendingCaller\": " + J(_pendingCaller)
                + ", \"pendingCriticalEmergency\": " + (_pendingActive && _pendingCritical ? "true" : "false")
                + ", \"lastDecision\": " + J(_lastDecision)
                + ", \"lastDetail\": " + J(_lastDetail)
                + ", \"lastTarget\": " + J(_lastTarget)
                + ", \"lastCaller\": " + J(_lastCaller)
                + ", \"lastDecisionUtc\": " + J(_lastDecisionUtc == DateTime.MinValue ? null : _lastDecisionUtc.ToString("o", CultureInfo.InvariantCulture))
                + ", \"promptCount\": " + _promptCount.ToString(CultureInfo.InvariantCulture)
                + ", \"approvedCount\": " + _approvedCount.ToString(CultureInfo.InvariantCulture)
                + ", \"declinedCount\": " + _declinedCount.ToString(CultureInfo.InvariantCulture)
                + ", \"disabledCount\": " + _disabledCount.ToString(CultureInfo.InvariantCulture)
                + ", \"rule\": " + J("natural map travel is the default; auto-travel starts only when the auto-travel setting is explicitly on (default off) and the operator answers yes to the center-screen trait-style inquiry; no teleport; decline or setting off leaves travel to the operator") + "}";
        }

        private static bool ShowInquiry(Settlement target, string targetName, string caller, bool criticalEmergency)
        {
            try
            {
                var elements = new List<InquiryElement>();
                elements.Add(new InquiryElement(
                    "yes",
                    "Auto-travel to " + targetName + "  [Y]",
                    null,
                    true,
                    "Approve auto-travel for this trip. The party travels on the map and the clock may fast-forward."));
                elements.Add(new InquiryElement(
                    "no",
                    "Traverse naturally  [N]",
                    null,
                    true,
                    "Do not move the main party. The operator travels the map and the mod waits for the next settlement."));

                var body = new StringBuilder();
                if (criticalEmergency)
                {
                    body.Append("Critical emergency: ");
                }
                else
                {
                    body.Append("Auto-travel request: ");
                }

                body.Append("the mod wants to travel the main party to " + targetName + " (" + caller + ").\n");
                body.Append("Auto-travel setting: " + (Enabled ? "on" : "off") + " (default off).\n");
                body.Append("Y = auto-travel now   N = traverse the map naturally.");
                if (criticalEmergency)
                {
                    body.Append("\nThis is a critical emergency request. No move starts without your answer.");
                }

                var data = new MultiSelectionInquiryData(
                    PromptTitle,
                    body.ToString(),
                    elements,
                    true,
                    1,
                    1,
                    "Auto-travel (Y)",
                    "Traverse naturally (N)",
                    selected => OnInquiryAffirmative(selected),
                    selected => OnInquiryNegative(selected),
                    PromptSound,
                    false);
                MBInformationManager.ShowMultiSelectionInquiry(data, false, true);
                return true;
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG AUTOTRAVEL] center inquiry failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        private static void OnInquiryAffirmative(List<InquiryElement> selected)
        {
            if (!_pendingActive || _suppressCallback)
            {
                return;
            }

            _resolvedApproved = true;
            _resolvedSource = "inquiry";
            _resolvedUtc = DateTime.UtcNow;
            _pendingActive = false;
        }

        private static void OnInquiryNegative(List<InquiryElement> selected)
        {
            if (!_pendingActive || _suppressCallback)
            {
                return;
            }

            _resolvedApproved = false;
            _resolvedSource = "inquiry";
            _resolvedUtc = DateTime.UtcNow;
            _pendingActive = false;
        }

        private static void DismissInquirySafe()
        {
            try
            {
                _suppressCallback = true;
                InformationManager.HideInquiry();
            }
            catch
            {
            }
            finally
            {
                _suppressCallback = false;
            }
        }

        private static bool IsSameRequest(Settlement target, string targetName, string caller)
        {
            if (_pendingTarget != null && target != null)
            {
                return ReferenceEquals(_pendingTarget, target)
                    && string.Equals(_pendingCaller, caller, StringComparison.OrdinalIgnoreCase);
            }

            return string.Equals(_pendingTargetName, targetName, StringComparison.OrdinalIgnoreCase)
                && string.Equals(_pendingCaller, caller, StringComparison.OrdinalIgnoreCase);
        }

        private static void ClearPendingState()
        {
            _pendingActive = false;
            _pendingTarget = null;
            _pendingTargetName = null;
            _pendingCaller = null;
            _pendingCritical = false;
            _pendingShownUtc = DateTime.MinValue;
            _pendingTimeoutUtc = DateTime.MinValue;
            _resolvedApproved = null;
            _resolvedSource = null;
            _resolvedUtc = DateTime.MinValue;
        }

        private static void RecordDecision(string decision, string detail, string caller, string targetName)
        {
            _lastDecision = decision ?? "none";
            _lastDetail = detail ?? string.Empty;
            _lastCaller = caller;
            _lastTarget = targetName;
            _lastDecisionUtc = DateTime.UtcNow;
            DebugLogger.Test(
                "[TBG AUTOTRAVEL] decision=" + _lastDecision + " caller=" + (caller ?? "unknown")
                    + " target=" + (targetName ?? "unknown") + " detail=" + _lastDetail,
                showInGame: false);
        }

        private static void EnsureSettingLoaded()
        {
            var now = DateTime.UtcNow;
            if (_enabledLoaded && (now - _lastSettingCheckUtc).TotalMilliseconds < 1000)
            {
                return;
            }

            _lastSettingCheckUtc = now;
            try
            {
                if (!File.Exists(SettingPath))
                {
                    _enabled = false;
                    _enabledLoaded = true;
                    return;
                }

                var stamp = File.GetLastWriteTimeUtc(SettingPath);
                if (_enabledLoaded && stamp == _lastSettingWriteUtc)
                {
                    return;
                }

                var text = File.ReadAllText(SettingPath);
                var match = EnabledRegex.Match(text);
                if (match.Success)
                {
                    _enabled = string.Equals(match.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
                }
                else
                {
                    _enabled = false;
                }

                _lastSettingWriteUtc = stamp;
                _enabledLoaded = true;
            }
            catch
            {
                _enabled = false;
                _enabledLoaded = true;
            }
        }

        private static string SafeSettlementName(Settlement settlement)
        {
            if (settlement == null)
            {
                return "unknown";
            }

            try
            {
                return settlement.Name?.ToString() ?? settlement.StringId ?? "unknown";
            }
            catch
            {
                return settlement.StringId ?? "unknown";
            }
        }

        private static string J(string value)
        {
            if (value == null)
            {
                return "null";
            }

            return "\"" + value
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n") + "\"";
        }
    }
}
