using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Structured, human-readable step log for trading, blacksmithing, resting and
    /// rescue routing. Every event goes to the debug log, an append-only JSONL file and
    /// a small snapshot JSON. Key milestones also go to the in-game message feed and a
    /// right-side map notification with an icon style from the game's notification prefab.
    /// </summary>
    public static class GranularActivityService
    {
        public const string NativeConsoleCommand = "tbg.activity_log";
        public const string JsonlFileName = "BlacksmithGuild_ActivityTrace.jsonl";
        public const string SnapshotFileName = "BlacksmithGuild_ActivityTrace.json";

        private const int MaxRecent = 150;
        private const int MaxDetailChars = 800;
        private const int MaxNoticeChars = 500;
        private const double SnapshotIntervalSec = 1.0;
        private static readonly object Sync = new object();
        private static readonly List<ActivityEvent> Recent = new List<ActivityEvent>();
        private static DateTime _lastSnapshotWriteUtc = DateTime.MinValue;

        public sealed class ActivityEvent
        {
            public string AtUtc;
            public string Domain;
            public string Step;
            public string Detail;
            public string Severity;
            public Dictionary<string, string> Fields;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("activity_log", "tbg")]
        public static string ActivityLogNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0
                ? "tail"
                : (arguments[0] ?? "tail").Trim().ToLowerInvariant();
            if (action == "status")
            {
                return "tbg.activity_log: events=" + Recent.Count
                    + ", jsonl=" + Path.Combine(BasePath.Name, JsonlFileName)
                    + ", snapshot=" + Path.Combine(BasePath.Name, SnapshotFileName);
            }

            if (action == "tail")
            {
                var count = 20;
                if (arguments != null && arguments.Count > 1)
                {
                    int.TryParse(arguments[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out count);
                }

                return FormatTail(count);
            }

            if (action == "help")
            {
                return "Usage: tbg.activity_log [tail [count] | status | help]. Shows recent granular trade, forge, rest and rescue steps.";
            }

            return FormatTail(20);
        }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, NativeConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = $"TBG backend command '{name}' is not recognized.";
                return false;
            }

            detail = ActivityLogNativeConsoleCommand(arguments);
            return true;
        }

        public static void Trace(
            string domain,
            string step,
            string detail,
            IDictionary<string, string> fields = null,
            string severity = "info")
        {
            var item = new ActivityEvent
            {
                AtUtc = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture),
                Domain = string.IsNullOrWhiteSpace(domain) ? "general" : domain,
                Step = string.IsNullOrWhiteSpace(step) ? "step" : step,
                Detail = Shorten(detail, MaxDetailChars),
                Severity = string.IsNullOrWhiteSpace(severity) ? "info" : severity,
                Fields = fields == null
                    ? new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
                    : new Dictionary<string, string>(fields, StringComparer.OrdinalIgnoreCase)
            };

            string readable;
            lock (Sync)
            {
                Recent.Add(item);
                if (Recent.Count > MaxRecent)
                {
                    Recent.RemoveAt(0);
                }

                readable = FormatLine(item);
                try
                {
                    AppendJsonLine(item);
                    var now = DateTime.UtcNow;
                    if ((now - _lastSnapshotWriteUtc).TotalSeconds >= SnapshotIntervalSec)
                    {
                        _lastSnapshotWriteUtc = now;
                        WriteSnapshot();
                    }
                }
                catch (Exception ex)
                {
                    DebugLogger.Test("[TBG TRACE] write failed: " + ex.Message, showInGame: false);
                }
            }

            DebugLogger.Test("[TBG TRACE] " + readable, showInGame: false);
        }

        public static void ShowConsoleLine(string domain, string step, string detail)
        {
            // Granular steps belong in the trace, receipts and native console, not the in-game feed.
            Trace("console", step, domain + ": " + detail);
        }

        public static void Notify(
            string domain,
            string step,
            string detail,
            string iconStyle = TbgNotificationStyle.DefaultIconStyle,
            string severity = "info",
            CampaignVec2? position = null)
        {
            detail = Shorten(detail, MaxNoticeChars);
            Trace(domain, step, detail, null, severity);
            if (!ShouldShowInGameNotice(domain, step, severity))
            {
                return;
            }

            var line = ModDisplay.CompactLine("TBG " + domain, detail);
            try
            {
                switch ((severity ?? "info").ToLowerInvariant())
                {
                    case "success":
                        InGameNotice.Success(line);
                        break;
                    case "warn":
                    case "warning":
                    case "critical":
                        InGameNotice.Warn(line);
                        break;
                    case "fail":
                        InGameNotice.Fail(line);
                        break;
                    default:
                        InGameNotice.Info(line);
                        break;
                }
            }
            catch
            {
            }

            TbgMapNotificationService.Show(
                "Blacksmith Guild — " + domain,
                detail ?? string.Empty,
                string.IsNullOrWhiteSpace(iconStyle) ? TbgNotificationStyle.DefaultIconStyle : iconStyle,
                position);
        }

        private static bool ShouldShowInGameNotice(string domain, string step, string severity)
        {
            var level = (severity ?? "info").Trim().ToLowerInvariant();
            var area = (domain ?? string.Empty).Trim();
            var action = (step ?? string.Empty).Trim().ToLowerInvariant();

            // Routine forge, rest, trade and route steps stay in the trace, receipts and
            // native console. Only rare outcomes reach the map notification edge.
            if (string.Equals(area, "Party Rescue", StringComparison.OrdinalIgnoreCase))
            {
                return action == "resolved" || action == "helper_lost" || action == "timeout";
            }

            if (string.Equals(area, "Named Ladder", StringComparison.OrdinalIgnoreCase)
                && action == "forged")
            {
                return true;
            }

            if (string.Equals(area, "Trade Route", StringComparison.OrdinalIgnoreCase)
                && action == "mission_done")
            {
                return true;
            }

            if (level == "critical" || level == "fail")
            {
                return true;
            }

            return false;
        }

        public static void TradeStep(
            string step,
            string detail,
            string item = null,
            int quantity = 0,
            float unitPrice = 0f,
            float averagePrice = 0f,
            float marginPercent = 0f,
            string settlement = null,
            string classification = null,
            string profitType = null)
        {
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            Add(fields, "item", item);
            Add(fields, "qty", quantity != 0 ? quantity.ToString(CultureInfo.InvariantCulture) : null);
            Add(fields, "unitPrice", unitPrice != 0f ? unitPrice.ToString("0.##", CultureInfo.InvariantCulture) : null);
            Add(fields, "averagePrice", averagePrice != 0f ? averagePrice.ToString("0.##", CultureInfo.InvariantCulture) : null);
            Add(fields, "marginPct", marginPercent.ToString("0.##", CultureInfo.InvariantCulture));
            Add(fields, "settlement", settlement);
            Add(fields, "class", classification);
            Add(fields, "profitType", profitType);
            Trace("trade", step, detail, fields);
        }

        public static void ForgeStep(
            string step,
            string detail,
            string hero = null,
            string action = null,
            string target = null,
            string result = null,
            int staminaBefore = -1,
            int staminaAfter = -1)
        {
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            Add(fields, "hero", hero);
            Add(fields, "action", action);
            Add(fields, "target", target);
            Add(fields, "result", result);
            if (staminaBefore >= 0)
            {
                Add(fields, "staminaBefore", staminaBefore.ToString(CultureInfo.InvariantCulture));
            }

            if (staminaAfter >= 0)
            {
                Add(fields, "staminaAfter", staminaAfter.ToString(CultureInfo.InvariantCulture));
            }

            Trace("forge", step, detail, fields);
        }

        public static void RestStep(
            string step,
            string detail,
            string settlement = null,
            float predictedHours = 0f,
            float elapsedHours = 0f,
            string reason = null)
        {
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            Add(fields, "settlement", settlement);
            Add(fields, "predictedHours", predictedHours != 0f ? predictedHours.ToString("0.##", CultureInfo.InvariantCulture) : null);
            Add(fields, "elapsedHours", elapsedHours != 0f ? elapsedHours.ToString("0.##", CultureInfo.InvariantCulture) : null);
            Add(fields, "reason", reason);
            Trace("rest", step, detail, fields);
        }

        public static void RouteStep(
            string step,
            string detail,
            string destination = null,
            string kind = null,
            string reason = null)
        {
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            Add(fields, "destination", destination);
            Add(fields, "kind", kind);
            Add(fields, "reason", reason);
            Trace("route", step, detail, fields);
        }

        public static void RescueStep(
            string step,
            string detail,
            IDictionary<string, string> fields = null,
            string severity = "warn")
        {
            Trace("rescue", step, detail, fields, severity);
        }

        public static string FormatTail(int count)
        {
            count = Math.Max(1, Math.Min(count, MaxRecent));
            lock (Sync)
            {
                if (Recent.Count == 0)
                {
                    return "TBG activity log is empty.";
                }

                var start = Math.Max(0, Recent.Count - count);
                var lines = new List<string>
                {
                    "TBG activity log (last " + (Recent.Count - start) + " of " + Recent.Count + "):"
                };
                for (var i = start; i < Recent.Count; i++)
                {
                    lines.Add(FormatLine(Recent[i]));
                }

                return string.Join("\n", lines);
            }
        }

        private static string FormatLine(ActivityEvent item)
        {
            var time = item.AtUtc;
            try
            {
                time = DateTime.Parse(item.AtUtc, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind)
                    .ToString("HH:mm:ss", CultureInfo.InvariantCulture);
            }
            catch
            {
            }

            var fields = item.Fields != null && item.Fields.Count > 0
                ? " | " + string.Join(", ", item.Fields
                    .Where(p => !string.IsNullOrWhiteSpace(p.Value))
                    .Select(p => p.Key + "=" + p.Value))
                : string.Empty;
            return time + " [" + item.Severity + "] " + item.Domain + "." + item.Step + ": "
                + item.Detail + fields;
        }

        private static void Add(Dictionary<string, string> fields, string key, string value)
        {
            if (!string.IsNullOrWhiteSpace(value))
            {
                fields[key] = value;
            }
        }

        private static void AppendJsonLine(ActivityEvent item)
        {
            var path = Path.Combine(BasePath.Name, JsonlFileName);
            GuildLog.EnqueueFileLine(path, SerializeEvent(item) + Environment.NewLine);
        }

        private static string Shorten(string value, int maxChars)
        {
            if (string.IsNullOrEmpty(value) || value.Length <= maxChars)
            {
                return value ?? string.Empty;
            }

            return value.Substring(0, maxChars) + "...";
        }

        private static void WriteSnapshot()
        {
            var sb = new StringBuilder();
            sb.AppendLine("{");
            sb.AppendLine("  \"schema\": \"tbg.activity-trace/v1\",");
            sb.AppendLine("  \"generatedUtc\": \"" + Escape(DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture)) + "\",");
            sb.AppendLine("  \"events\": [");
            for (var i = 0; i < Recent.Count; i++)
            {
                sb.Append("    ").Append(SerializeEvent(Recent[i]));
                sb.AppendLine(i < Recent.Count - 1 ? "," : string.Empty);
            }

            sb.AppendLine("  ]");
            sb.AppendLine("}");
            File.WriteAllText(Path.Combine(BasePath.Name, SnapshotFileName), sb.ToString(), new UTF8Encoding(false));
        }

        private static string SerializeEvent(ActivityEvent item)
        {
            var sb = new StringBuilder();
            sb.Append("{\"atUtc\":\"").Append(Escape(item.AtUtc)).Append("\"");
            sb.Append(",\"domain\":\"").Append(Escape(item.Domain)).Append("\"");
            sb.Append(",\"step\":\"").Append(Escape(item.Step)).Append("\"");
            sb.Append(",\"severity\":\"").Append(Escape(item.Severity)).Append("\"");
            sb.Append(",\"detail\":\"").Append(Escape(item.Detail)).Append("\"");
            sb.Append(",\"fields\":{");
            if (item.Fields != null)
            {
                var first = true;
                foreach (var pair in item.Fields)
                {
                    if (!first)
                    {
                        sb.Append(",");
                    }

                    first = false;
                    sb.Append("\"").Append(Escape(pair.Key)).Append("\":\"").Append(Escape(pair.Value)).Append("\"");
                }
            }

            sb.Append("}}");
            return sb.ToString();
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n")
                .Replace("\t", "\\t");
        }
    }
}
