using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;

namespace BlacksmithGuild.Trainer
{
    public sealed class TrainerConfig
    {
        public bool FoundFile { get; private set; }
        public string LoadError { get; private set; }
        public bool Enabled { get; private set; }
        public int MaxAttribute { get; private set; } = 10;
        public int MaxFocusPerSkill { get; private set; } = 5;
        public int MaxSkillLevel { get; private set; } = 330;
        public float LearningRateMultiplier { get; private set; } = 1f;
        public float FoodConsumptionMultiplier { get; private set; } = 1f;
        public float PregnancyChanceMultiplier { get; private set; } = 1f;
        public int MultipleBirthCount { get; private set; }
        public string PregnancyTargetName { get; private set; } = string.Empty;
        public bool DeliverBirthNow { get; private set; }
        public bool AutoBirth { get; private set; }
        public int PartySizeBonus { get; private set; }
        public int InventoryCapacityBonus { get; private set; }
        public int Gold { get; private set; }
        public int AddAttributePoints { get; private set; }
        public int AddFocusPoints { get; private set; }
        public int RenownTarget { get; private set; } = -1;
        public int ClanTier { get; private set; } = -1;
        public bool UnlockAllPerks { get; private set; }
        public bool IncludeCompanions { get; private set; }
        public Dictionary<string, int> AttributeTargets { get; private set; } = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int> SkillTargets { get; private set; } = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);

        internal void DisableAutoBirth()
        {
            AutoBirth = false;
        }

        public static TrainerConfig Load(string path)
        {
            var config = new TrainerConfig();
            if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            {
                return config;
            }

            config.FoundFile = true;
            try
            {
                var raw = File.ReadAllText(path);
                config.Enabled = ReadBool(raw, "enabled", false);
                config.MaxAttribute = Clamp(ReadInt(raw, "maxAttribute", 10), 1, 1000);
                config.MaxFocusPerSkill = Clamp(ReadInt(raw, "maxFocusPerSkill", 5), 1, 1000);
                config.MaxSkillLevel = Clamp(ReadInt(raw, "maxSkillLevel", 330), 1, 1000);
                config.LearningRateMultiplier = Clamp(ReadFloat(raw, "learningRateMultiplier", 1f), 0f, 1000f);
                config.FoodConsumptionMultiplier = Clamp(ReadFloat(raw, "foodConsumptionMultiplier", 1f), 0f, 1000f);
                config.PregnancyChanceMultiplier = Clamp(ReadFloat(raw, "pregnancyChanceMultiplier", 1f), 0f, 1000f);
                config.MultipleBirthCount = Clamp(ReadInt(raw, "multipleBirthCount", 0), 0, 16);
                config.PregnancyTargetName = ReadString(raw, "pregnancyTargetName", string.Empty);
                config.DeliverBirthNow = ReadBool(raw, "deliverBirthNow", false);
                config.AutoBirth = ReadBool(raw, "autoBirth", false);
                config.PartySizeBonus = Clamp(ReadInt(raw, "partySizeBonus", 0), 0, 100000);
                config.InventoryCapacityBonus = Clamp(ReadInt(raw, "inventoryCapacityBonus", 0), 0, 10000000);
                config.Gold = Clamp(ReadInt(raw, "gold", 0), 0, 100000000);
                config.AddAttributePoints = Clamp(ReadInt(raw, "addAttributePoints", 0), 0, 1000000);
                config.AddFocusPoints = Clamp(ReadInt(raw, "addFocusPoints", 0), 0, 1000000);
                config.RenownTarget = Clamp(ReadInt(raw, "renownTarget", -1), -1, 10000000);
                config.ClanTier = Clamp(ReadInt(raw, "clanTier", -1), -1, 20);
                config.UnlockAllPerks = ReadBool(raw, "unlockAllPerks", false);
                config.IncludeCompanions = ReadBool(raw, "includeCompanions", false);
                config.AttributeTargets = ReadMap(raw, "attributeTargets");
                config.SkillTargets = ReadMap(raw, "skillTargets");

                foreach (var target in config.AttributeTargets.Values)
                {
                    if (target > config.MaxAttribute)
                    {
                        config.MaxAttribute = Clamp(target, 1, 1000);
                    }
                }

                foreach (var target in config.SkillTargets.Values)
                {
                    if (target > config.MaxSkillLevel)
                    {
                        config.MaxSkillLevel = Clamp(target, 1, 1000);
                    }
                }
            }
            catch (Exception ex)
            {
                config.LoadError = ex.Message;
                config.Enabled = false;
            }

            return config;
        }

        private static int Clamp(int value, int min, int max)
        {
            return value < min ? min : value > max ? max : value;
        }

        private static float Clamp(float value, float min, float max)
        {
            if (float.IsNaN(value) || float.IsInfinity(value))
            {
                return min;
            }

            return value < min ? min : value > max ? max : value;
        }

        private static string ReadString(string raw, string name, string fallback)
        {
            var match = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"",
                RegexOptions.IgnoreCase);
            if (!match.Success)
            {
                return fallback;
            }

            try
            {
                return Regex.Unescape(match.Groups[1].Value);
            }
            catch
            {
                return match.Groups[1].Value;
            }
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

            return int.TryParse(match.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var value)
                ? value
                : fallback;
        }

        private static float ReadFloat(string raw, string name, float fallback)
        {
            var match = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*(-?\\d+(?:\\.\\d+)?)",
                RegexOptions.IgnoreCase);
            if (!match.Success)
            {
                return fallback;
            }

            return float.TryParse(match.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var value)
                ? value
                : fallback;
        }

        private static Dictionary<string, int> ReadMap(string raw, string name)
        {
            var result = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var block = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*\\{([^}]*)\\}",
                RegexOptions.IgnoreCase | RegexOptions.Singleline);
            if (!block.Success)
            {
                return result;
            }

            foreach (Match pair in Regex.Matches(block.Groups[1].Value, "\"([^\"]+)\"\\s*:\\s*(-?\\d+)"))
            {
                if (int.TryParse(pair.Groups[2].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var value))
                {
                    result[pair.Groups[1].Value] = Clamp(value, 1, 1000);
                }
            }

            return result;
        }
    }
}
