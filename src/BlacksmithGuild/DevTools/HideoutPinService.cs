using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Pin-only service for revealed hideouts. Uses the same native VisualTrackerManager
    /// registration as the hideout nameplate track button. It never unpins or untracks
    /// any existing marker. Can be called from the native Bannerlord console
    /// (tbg.pin_hideout [nearest|stringId|name]) or from the hidden TBG console backend.
    /// </summary>
    public static class HideoutPinService
    {
        public const string PinHideoutConsoleCommand = "tbg.pin_hideout";
        public const string PinHideoutSource = "console.pin_hideout";
        public const string UiNameplateSource = "ui.hideout_nameplate_capsule";
        public const string ResultFileName = "BlacksmithGuild_HideoutPin.json";

        private static string _lastFailReason;

        public static string LastFailReason => _lastFailReason;
        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);

        [CommandLineFunctionality.CommandLineArgumentFunction("pin_hideout", "tbg")]
        public static string PinHideoutNativeConsoleCommand(List<string> arguments)
        {
            var target = JoinArguments(arguments);
            return TryPinHideout(target, out var detail)
                ? "Hideout pin: " + detail
                : "Hideout pin failed: " + detail;
        }

        /// <summary>
        /// Pins one revealed hideout. With no target (or "nearest"), pins the revealed
        /// hideout closest to the main party. With a target, matches a revealed hideout
        /// by exact string id or by name; ambiguous names are refused. Already-pinned
        /// hideouts are reported as AlreadyPinned and left untouched.
        /// </summary>
        public static bool TryPinHideout(string targetQuery, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            targetQuery = (targetQuery ?? string.Empty).Trim();
            var receipt = NewReceipt(PinHideoutSource, targetQuery);

            if (!IsCampaignContextReady())
            {
                return Fail(receipt, "campaign is not ready; load a save first", "Blocked", out detail);
            }

            if (!TeleportService.CanUseTeleportSurface(out var surfaceDetail))
            {
                return Fail(receipt, surfaceDetail ?? "the campaign map is not the active screen", "Blocked", out detail);
            }

            if (!TryCollectRevealedHideouts(MobileParty.MainParty.GetPosition2D, receipt, out var candidates, out detail))
            {
                return false;
            }

            if (candidates.Count == 0)
            {
                return Fail(
                    receipt,
                    "no revealed hideout found near the main party; move close to a hideout until its banner appears, then rerun",
                    "Blocked",
                    out detail);
            }

            if (!TrySelectRevealedHideout(candidates, targetQuery, receipt, out var chosen, out detail))
            {
                return false;
            }

            return PinSettlementInternal(chosen.Settlement, PinHideoutSource, targetQuery, receipt, out detail);
        }

        /// <summary>
        /// Collects every visible hideout with its distance to the main party.
        /// Returns false and writes the failure receipt when enumeration throws.
        /// </summary>
        private static bool TryCollectRevealedHideouts(
            Vec2 partyPosition,
            HideoutReceipt receipt,
            out List<HideoutCandidate> candidates,
            out string detail)
        {
            candidates = new List<HideoutCandidate>();
            detail = null;
            try
            {
                var hideouts = Hideout.All;
                if (hideouts == null)
                {
                    return true;
                }

                foreach (var hideout in hideouts)
                {
                    var settlement = hideout?.Settlement;
                    if (settlement == null || !settlement.IsHideout || !settlement.IsVisible)
                    {
                        continue;
                    }

                    var distance = partyPosition.Distance(settlement.Position.ToVec2());
                    candidates.Add(new HideoutCandidate(settlement, distance));
                }

                return true;
            }
            catch (Exception ex)
            {
                return Fail(receipt, $"could not enumerate hideouts: {ex.Message}", "Failed", out detail);
            }
        }

        /// <summary>
        /// Applies the target-query rule: empty or "nearest" picks the closest hideout;
        /// otherwise an exact string id wins, then a unique normalized name. Ambiguous
        /// names are refused with the matching ids and distances.
        /// </summary>
        private static bool TrySelectRevealedHideout(
            List<HideoutCandidate> candidates,
            string targetQuery,
            HideoutReceipt receipt,
            out HideoutCandidate chosen,
            out string detail)
        {
            chosen = null;
            detail = null;
            var treatAsNearest = targetQuery.Length == 0
                || string.Equals(targetQuery, "nearest", StringComparison.OrdinalIgnoreCase);
            if (treatAsNearest)
            {
                chosen = candidates.OrderBy(c => c.Distance).First();
                return true;
            }

            var exactId = candidates.FirstOrDefault(
                c => string.Equals(c.Settlement.StringId, targetQuery, StringComparison.OrdinalIgnoreCase));
            if (exactId != null)
            {
                chosen = exactId;
                return true;
            }

            var normalizedQuery = Normalize(targetQuery);
            var matches = candidates
                .Where(c => Normalize(c.Settlement.Name?.ToString()) == normalizedQuery)
                .ToList();
            if (matches.Count == 0)
            {
                var known = FormatCandidateList(candidates.OrderBy(c => c.Distance).Take(8));
                return Fail(
                    receipt,
                    $"no revealed hideout matches '{targetQuery}'; revealed hideouts: {known}",
                    "Blocked",
                    out detail);
            }

            if (matches.Count > 1)
            {
                var ids = FormatCandidateList(matches.OrderBy(c => c.Distance));
                return Fail(
                    receipt,
                    $"'{targetQuery}' matches more than one revealed hideout: {ids}; pass the string id instead",
                    "Blocked",
                    out detail);
            }

            chosen = matches[0];
            return true;
        }

        private static string FormatCandidateList(IEnumerable<HideoutCandidate> candidates)
        {
            return string.Join(", ", candidates.Select(c => $"{c.Settlement.StringId} ({Format(c.Distance)})"));
        }

        private static bool IsCampaignContextReady()
        {
            return Campaign.Current != null && Hero.MainHero != null && MobileParty.MainParty != null;
        }

        private static bool IsTrackerReady()
        {
            return IsCampaignContextReady() && Campaign.Current.VisualTrackerManager != null;
        }

        /// <summary>
        /// Pin-only entry for the hideout nameplate UI fix. Returns true when the hideout
        /// is pinned (now or already), false when the pin could not be confirmed.
        /// </summary>
        public static bool TryPinSettlement(Settlement settlement, string source, out string detail)
        {
            _lastFailReason = null;
            detail = null;
            var receipt = NewReceipt(source ?? PinHideoutSource, settlement?.StringId ?? string.Empty);
            if (settlement == null || !settlement.IsHideout)
            {
                return Fail(receipt, "target is not a hideout", "Blocked", out detail);
            }

            if (!IsTrackerReady())
            {
                return Fail(receipt, "campaign is not ready; load a save first", "Blocked", out detail);
            }

            return PinSettlementInternal(settlement, source ?? PinHideoutSource, settlement.StringId, receipt, out detail);
        }

        private static bool PinSettlementInternal(
            Settlement settlement,
            string source,
            string targetQuery,
            HideoutReceipt receipt,
            out string detail)
        {
            detail = null;
            receipt.Source = source ?? PinHideoutSource;
            receipt.TargetQuery = targetQuery ?? string.Empty;
            receipt.TargetId = settlement.StringId;
            receipt.TargetName = settlement.Name?.ToString() ?? "Hideout";
            receipt.TargetType = "hideout";
            receipt.Discovered = settlement.IsVisible;
            var timeControlBefore = CaptureTimeControlMode();

            try
            {
                if (!IsTrackerReady())
                {
                    return Fail(receipt, "campaign is not ready; load a save first", "Blocked", out detail);
                }

                receipt.X = settlement.Position.X;
                receipt.Y = settlement.Position.Y;
                receipt.Distance = MobileParty.MainParty.GetPosition2D.Distance(settlement.Position.ToVec2());

                var tracker = Campaign.Current.VisualTrackerManager;
                var wasTracked = tracker.CheckTracked(settlement);
                receipt.WasTracked = wasTracked;

                if (wasTracked)
                {
                    receipt.Status = "AlreadyPinned";
                    receipt.NowTracked = true;
                    receipt.Detail =
                        $"revealed hideout '{receipt.TargetName}' ({receipt.TargetId}) is already pinned; " +
                        "left unchanged (pin-only, never unpinned)";
                    detail = receipt.Detail;
                    WriteReceipt(receipt);
                    DebugLogger.Test($"[TBG HIDEOUT PIN] {receipt.Detail}", showInGame: false);
                    ForgeStatus.SetTest(PinHideoutConsoleCommand, "PASS", receipt.Detail);
                    return true;
                }

                // Same native call as SettlementNameplateVM.Track(): register the settlement
                // in the visual tracker. No untrack/remove path exists in this service.
                tracker.RegisterObject(settlement);
                var nowTracked = tracker.CheckTracked(settlement);
                receipt.NowTracked = nowTracked;
                if (!nowTracked)
                {
                    return Fail(receipt, $"native tracker did not keep hideout '{receipt.TargetId}' pinned", "Failed", out detail);
                }

                receipt.Status = "Ok";
                receipt.Detail =
                    $"pinned revealed hideout '{receipt.TargetName}' ({receipt.TargetId}) at " +
                    $"({Format(receipt.X)}, {Format(receipt.Y)}), {Format(receipt.Distance)} map units from the main party";
                detail = receipt.Detail;
                WriteReceipt(receipt);
                DebugLogger.Test($"[TBG HIDEOUT PIN] {receipt.Detail}", showInGame: false);
                InGameNotice.Success(ModDisplay.CompactLine("Hideout pin", $"Pinned {receipt.TargetName} on the map."));
                ForgeStatus.SetTest(PinHideoutConsoleCommand, "PASS", receipt.Detail);
                return true;
            }
            catch (Exception ex)
            {
                return Fail(receipt, $"native tracker pin failed: {ex.Message}", "Failed", out detail);
            }
            finally
            {
                RestoreTimeControlModeIfChanged(timeControlBefore);
            }
        }

        private static CampaignTimeControlMode? CaptureTimeControlMode()
        {
            try
            {
                return Campaign.Current != null ? Campaign.Current.TimeControlMode : (CampaignTimeControlMode?)null;
            }
            catch
            {
                return null;
            }
        }

        private static void RestoreTimeControlModeIfChanged(CampaignTimeControlMode? before)
        {
            if (!before.HasValue || Campaign.Current == null)
            {
                return;
            }

            try
            {
                var duringPin = Campaign.Current.TimeControlMode;
                if (duringPin == before.Value)
                {
                    return;
                }

                Campaign.Current.TimeControlMode = before.Value;
                DebugLogger.Test(
                    $"[TBG HIDEOUT PIN] preserved time control mode {before.Value} after pin (was {duringPin})",
                    showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG HIDEOUT PIN] time control preserve failed: {ex.Message}", showInGame: false);
            }
        }

        private static HideoutReceipt NewReceipt(string source, string targetQuery)
        {
            return new HideoutReceipt
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o"),
                Source = source ?? PinHideoutSource,
                TargetQuery = targetQuery ?? string.Empty,
                Status = "Failed"
            };
        }

        private static bool Fail(HideoutReceipt receipt, string message, string status, out string detail)
        {
            detail = message ?? string.Empty;
            receipt.Status = status ?? "Failed";
            receipt.Detail = detail;
            receipt.NowTracked = receipt.WasTracked;
            WriteReceipt(receipt);
            _lastFailReason = detail;
            DebugLogger.Test($"[TBG HIDEOUT PIN] {receipt.Source} {receipt.Status}: {detail}", showInGame: false);
            ForgeStatus.SetTest(
                PinHideoutConsoleCommand,
                string.Equals(receipt.Status, "Failed", StringComparison.Ordinal) ? "FAIL" : "BLOCKED",
                detail);
            return false;
        }

        private static void WriteReceipt(HideoutReceipt receipt)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"schemaVersion\": 1,");
                sb.AppendLine($"  \"generatedUtc\": \"{Escape(receipt.GeneratedUtc)}\",");
                sb.AppendLine($"  \"source\": \"{Escape(receipt.Source)}\",");
                sb.AppendLine($"  \"status\": \"{Escape(receipt.Status)}\",");
                sb.AppendLine($"  \"detail\": \"{Escape(receipt.Detail)}\",");
                sb.AppendLine($"  \"targetQuery\": \"{Escape(receipt.TargetQuery)}\",");
                sb.AppendLine($"  \"targetId\": {FormatNullable(receipt.TargetId)},");
                sb.AppendLine($"  \"targetName\": {FormatNullable(receipt.TargetName)},");
                sb.AppendLine($"  \"targetType\": \"{Escape(receipt.TargetType ?? "hideout")}\",");
                sb.AppendLine($"  \"discovered\": {(receipt.Discovered ? "true" : "false")},");
                sb.AppendLine($"  \"wasTracked\": {(receipt.WasTracked ? "true" : "false")},");
                sb.AppendLine($"  \"nowTracked\": {(receipt.NowTracked ? "true" : "false")},");
                sb.AppendLine($"  \"x\": {Format(receipt.X)},");
                sb.AppendLine($"  \"y\": {Format(receipt.Y)},");
                sb.AppendLine($"  \"distance\": {Format(receipt.Distance)},");
                sb.AppendLine($"  \"campaignUniqueId\": \"{Escape(SafeCampaignId())}\",");
                sb.AppendLine("  \"pinOnly\": true");
                sb.AppendLine("}");
                File.WriteAllText(ResultPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG HIDEOUT PIN] Failed to write receipt: {ex.Message}", showInGame: false);
            }
        }

        private static string SafeCampaignId()
        {
            try
            {
                return Campaign.Current?.UniqueGameId ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        private static string JoinArguments(List<string> arguments)
        {
            if (arguments == null || arguments.Count == 0)
            {
                return string.Empty;
            }

            return string.Join(" ", arguments.Where(a => !string.IsNullOrWhiteSpace(a)).Select(a => a.Trim()));
        }

        private static string Normalize(string value)
        {
            if (string.IsNullOrEmpty(value))
            {
                return string.Empty;
            }

            var sb = new StringBuilder(value.Length);
            foreach (var ch in value)
            {
                if (char.IsLetterOrDigit(ch))
                {
                    sb.Append(char.ToLowerInvariant(ch));
                }
            }

            return sb.ToString();
        }

        private static string Format(float value)
        {
            return value.ToString("0.##", CultureInfo.InvariantCulture);
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }

        private static string FormatNullable(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
        }

        private sealed class HideoutCandidate
        {
            public HideoutCandidate(Settlement settlement, float distance)
            {
                Settlement = settlement;
                Distance = distance;
            }

            public Settlement Settlement { get; }
            public float Distance { get; }
        }

        private sealed class HideoutReceipt
        {
            public string GeneratedUtc { get; set; }
            public string Source { get; set; }
            public string Status { get; set; }
            public string Detail { get; set; }
            public string TargetQuery { get; set; }
            public string TargetId { get; set; }
            public string TargetName { get; set; }
            public string TargetType { get; set; }
            public bool Discovered { get; set; }
            public bool WasTracked { get; set; }
            public bool NowTracked { get; set; }
            public float X { get; set; }
            public float Y { get; set; }
            public float Distance { get; set; }
        }
    }
}
