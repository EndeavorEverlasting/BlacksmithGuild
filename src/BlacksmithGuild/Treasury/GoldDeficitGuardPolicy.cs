using System;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;

namespace BlacksmithGuild.Treasury
{
    public sealed class GoldDeficitGuardSettings
    {
        public bool Enabled { get; set; }
        public int TargetGold { get; set; }
        public int DeficitThreshold { get; set; }

        public GoldDeficitGuardSettings()
        {
            Enabled = true;
            TargetGold = GoldDeficitGuardPolicy.DefaultTargetGold;
            DeficitThreshold = GoldDeficitGuardPolicy.DefaultDeficitThreshold;
        }

        public static GoldDeficitGuardSettings Load(string path)
        {
            var settings = new GoldDeficitGuardSettings();
            if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            {
                return settings;
            }

            try
            {
                var raw = File.ReadAllText(path);
                settings.Enabled = ReadBool(raw, "enabled", true);
                settings.TargetGold = Clamp(
                    ReadInt(raw, "targetGold", GoldDeficitGuardPolicy.DefaultTargetGold),
                    1,
                    100000000);
                settings.DeficitThreshold = Clamp(
                    ReadInt(raw, "deficitThreshold", GoldDeficitGuardPolicy.DefaultDeficitThreshold),
                    1,
                    100000000);
            }
            catch
            {
                // Keep safe defaults if the optional config is unreadable.
            }

            return settings;
        }

        private static int Clamp(int value, int min, int max)
        {
            return value < min ? min : value > max ? max : value;
        }

        private static bool ReadBool(string raw, string name, bool fallback)
        {
            var match = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*(true|false)",
                RegexOptions.IgnoreCase);
            if (!match.Success)
            {
                return fallback;
            }

            return string.Equals(match.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
        }

        private static int ReadInt(string raw, string name, int fallback)
        {
            var match = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*(-?\\d+)",
                RegexOptions.IgnoreCase);
            if (!match.Success)
            {
                return fallback;
            }

            int value;
            return int.TryParse(match.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out value)
                ? value
                : fallback;
        }
    }

    public sealed class GoldDeficitGuardEvaluation
    {
        public bool HasAnchor { get; set; }
        public bool AnchorInitialized { get; set; }
        public bool Triggered { get; set; }
        public int PreviousAnchor { get; set; }
        public int CurrentGold { get; set; }
        public int NextAnchor { get; set; }
        public int DeficitFromAnchor { get; set; }
        public int GrantGold { get; set; }
    }

    public static class GoldDeficitGuardPolicy
    {
        public const int DefaultTargetGold = 1000000;
        public const int DefaultDeficitThreshold = 250000;

        public static GoldDeficitGuardEvaluation Evaluate(
            int currentGold,
            int anchorGold,
            bool hasAnchor,
            GoldDeficitGuardSettings settings)
        {
            var effectiveSettings = settings ?? new GoldDeficitGuardSettings();
            var safeCurrent = currentGold < 0 ? 0 : currentGold;
            var evaluation = new GoldDeficitGuardEvaluation
            {
                CurrentGold = safeCurrent,
                PreviousAnchor = hasAnchor ? anchorGold : -1,
                HasAnchor = hasAnchor,
                NextAnchor = hasAnchor ? anchorGold : safeCurrent
            };

            if (!hasAnchor)
            {
                evaluation.AnchorInitialized = true;
                evaluation.NextAnchor = safeCurrent;
                evaluation.HasAnchor = true;
                return evaluation;
            }

            var highWater = Math.Max(anchorGold, safeCurrent);
            var deficit = highWater - safeCurrent;
            evaluation.NextAnchor = highWater;
            evaluation.DeficitFromAnchor = deficit;

            if (!effectiveSettings.Enabled)
            {
                return evaluation;
            }

            if (deficit < effectiveSettings.DeficitThreshold)
            {
                return evaluation;
            }

            if (safeCurrent >= effectiveSettings.TargetGold)
            {
                // No grant is needed above the target. Rebase the measurement so the
                // next 250k drop is measured from the current level.
                evaluation.NextAnchor = safeCurrent;
                return evaluation;
            }

            evaluation.Triggered = true;
            evaluation.GrantGold = effectiveSettings.TargetGold - safeCurrent;
            evaluation.NextAnchor = effectiveSettings.TargetGold;
            return evaluation;
        }
    }
}
