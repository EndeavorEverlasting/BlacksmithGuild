using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;

namespace BlacksmithGuild.Smithing
{
    /// <summary>
    /// Optional operator tuning file <c>BlacksmithGuild_SmithingTargets.json</c> in the game root.
    /// It sets targeted currencies, targeted items, stamina lock and priority occupations.
    /// Missing file or missing fields fall back to doctrine defaults.
    /// </summary>
    public sealed class BlacksmithingConfig
    {
        public const string ConfigFileName = "BlacksmithGuild_SmithingTargets.json";

        public bool FoundFile { get; private set; }
        public string LoadError { get; private set; }
        public BlacksmithingPolicy Policy { get; private set; } = new BlacksmithingPolicy();
        public Dictionary<string, int> TargetedCurrencies { get; private set; } =
            new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int> CurrencyFloors { get; private set; } =
            new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        public List<string> TargetedItems { get; private set; } = new List<string>();
        public List<string> PreferredQuestOccupations { get; private set; } =
            new List<string> { "GangLeader", "Artisan", "Merchant" };

        public static BlacksmithingConfig Load(string path)
        {
            var config = new BlacksmithingConfig();
            if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            {
                return config;
            }

            config.FoundFile = true;
            try
            {
                var raw = File.ReadAllText(path);
                var policy = new BlacksmithingPolicy
                {
                    StaminaLockThreshold = Clamp(ReadInt(raw, "staminaLock", 10), 0, 1000),
                    RefineStaminaCost = Clamp(ReadInt(raw, "refineStaminaCost", 5), 1, 1000),
                    SmeltStaminaCost = Clamp(ReadInt(raw, "smeltStaminaCost", 10), 1, 1000),
                    ForgeStaminaCost = Clamp(ReadInt(raw, "forgeStaminaCost", 15), 1, 1000),
                    MaxStepsPerRun = Clamp(ReadInt(raw, "maxStepsPerRun", 40), 1, 500),
                    MaxActionsPerRun = Clamp(ReadInt(raw, "maxActionsPerRun", 10), 1, 500),
                    CharcoalFloor = Clamp(ReadInt(raw, "charcoalFloor", 2), 0, 100000),
                    HardwoodFloor = Clamp(ReadInt(raw, "hardwoodFloor", 4), 0, 100000),
                    PreferDoubleRefreshFirst = ReadBool(raw, "preferDoubleRefreshFirst", false),
                    RefineHardwoodToCharcoal = ReadBool(raw, "refineHardwoodToCharcoal", true),
                    ResupplyWhenNoSmeltables = ReadBool(raw, "resupplyWhenNoSmeltables", true),
                    ResupplyGoldFloor = Clamp(ReadInt(raw, "resupplyGoldFloor", 1000), 0, 100000000),
                    ResupplyMaxWeaponsPerTown = Clamp(ReadInt(raw, "resupplyMaxWeaponsPerTown", 12), 1, 200)
                };

                var occupations = ReadStringArray(raw, "preferredQuestOccupations");
                if (occupations.Count > 0)
                {
                    policy.PreferredQuestOccupations = occupations;
                }

                config.Policy = policy;
                config.TargetedCurrencies = ReadMap(raw, "targetedCurrencies");
                config.CurrencyFloors = ReadMap(raw, "currencyFloors");
                config.TargetedItems = ReadStringArray(raw, "targetedItems");
                config.PreferredQuestOccupations = policy.PreferredQuestOccupations;
            }
            catch (Exception ex)
            {
                config.LoadError = ex.Message;
            }

            return config;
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

            return int.TryParse(match.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var value)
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
                    result[pair.Groups[1].Value] = Math.Max(0, value);
                }
            }

            return result;
        }

        private static List<string> ReadStringArray(string raw, string name)
        {
            var result = new List<string>();
            var block = Regex.Match(
                raw ?? string.Empty,
                "\"" + Regex.Escape(name) + "\"\\s*:\\s*\\[([^\\]]*)\\]",
                RegexOptions.IgnoreCase | RegexOptions.Singleline);
            if (!block.Success)
            {
                return result;
            }

            foreach (Match item in Regex.Matches(block.Groups[1].Value, "\"([^\"]+)\""))
            {
                var value = item.Groups[1].Value.Trim();
                if (value.Length > 0 && !result.Contains(value))
                {
                    result.Add(value);
                }
            }

            return result;
        }
    }
}
