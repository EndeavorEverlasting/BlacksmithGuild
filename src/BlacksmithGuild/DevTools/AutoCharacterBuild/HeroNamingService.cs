using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.QuickStart;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterCreationContent;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    /// <summary>
    /// Gives the main hero a deterministic name during bootstrap and repairs a blank main hero
    /// on load. The default naming convention lives here; hosts can override it without a rebuild
    /// through BlacksmithGuild_HeroNaming.json ({"heroName":"..."}).
    /// </summary>
    public static class HeroNamingService
    {
        public const string DefaultHeroName = "Cheeks McClappeth";
        public const string ConfigFileName = "BlacksmithGuild_HeroNaming.json";
        public const string ResultFileName = "BlacksmithGuild_HeroNamingResult.json";
        public const string ApplyCommand = "ApplyHeroNaming";
        public const string ShowCommand = "ShowHeroNaming";
        public const int MaxHeroNameLength = 60;

        private static bool _autoRepairFailedLogged;
        private static string _lastAutoRepairName;

        public static string ConfigPath => Path.Combine(BasePath.Name, ConfigFileName);
        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);

        public static string LoadPreferredName()
        {
            try
            {
                if (!File.Exists(ConfigPath))
                {
                    return DefaultHeroName;
                }

                var raw = File.ReadAllText(ConfigPath);
                var match = Regex.Match(raw ?? string.Empty, "\"heroName\"\\s*:\\s*\"([^\"]*)\"", RegexOptions.IgnoreCase);
                if (!match.Success)
                {
                    match = Regex.Match(raw ?? string.Empty, "\"defaultName\"\\s*:\\s*\"([^\"]*)\"", RegexOptions.IgnoreCase);
                }

                if (match.Success)
                {
                    var configured = NormalizeName(match.Groups[1].Value);
                    if (!string.IsNullOrEmpty(configured))
                    {
                        return configured;
                    }
                }
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG NAMING] could not read {ConfigFileName}: {ex.Message}; using default.", showInGame: false);
            }

            return DefaultHeroName;
        }

        public static string GetCurrentHeroName()
        {
            var hero = Hero.MainHero;
            return hero?.Name?.ToString() ?? string.Empty;
        }

        public static bool IsBlankName(string name)
        {
            return string.IsNullOrWhiteSpace(name);
        }

        public static bool ValidateName(string name, out string normalized, out string error)
        {
            normalized = NormalizeName(name);
            error = null;
            if (string.IsNullOrEmpty(normalized))
            {
                error = "hero name is empty";
                return false;
            }

            if (normalized.Length > MaxHeroNameLength)
            {
                error = $"hero name is longer than {MaxHeroNameLength} characters";
                return false;
            }

            return true;
        }

        /// <summary>Applies the configured name to the main hero during character creation and mirrors it in the review stage.</summary>
        public static bool ApplyDuringCharacterCreation(object state, string preferredName = null)
        {
            var name = preferredName;
            if (!ValidateName(name ?? LoadPreferredName(), out var normalized, out var error))
            {
                GuildLog.Info($"[TBG NAMING] character creation naming skipped: {error}.", showInGame: false);
                return false;
            }

            var applied = false;
            var content = CharacterCreationReflection.GetCharacterCreationContent(state);
            if (content is CharacterCreationContent creationContent)
            {
                try
                {
                    creationContent.SetMainCharacterName(normalized);
                    applied = true;
                }
                catch (Exception ex)
                {
                    GuildLog.Info($"[TBG NAMING] could not set character creation name: {ex.Message}", showInGame: false);
                }
            }

            string heroError = null;
            if (Hero.MainHero != null && ApplyToHero(Hero.MainHero, normalized, out heroError))
            {
                applied = true;
            }
            else if (Hero.MainHero != null && !string.IsNullOrEmpty(heroError))
            {
                GuildLog.Info($"[TBG NAMING] could not set hero name during creation: {heroError}", showInGame: false);
            }

            if (applied)
            {
                GuildLog.Info($"[TBG NAMING] character creation name set to '{normalized}'.", showInGame: false);
            }

            return applied;
        }

        /// <summary>Repairs a blank main hero once the campaign is on the map. Non-blank names are never overwritten.</summary>
        public static void EnsureMainHeroNamedIfBlank()
        {
            var hero = Hero.MainHero;
            if (hero == null || !IsBlankName(GetCurrentHeroName()))
            {
                _autoRepairFailedLogged = false;
                _lastAutoRepairName = null;
                return;
            }

            var name = LoadPreferredName();
            if (string.Equals(_lastAutoRepairName, name, StringComparison.Ordinal) && _autoRepairFailedLogged)
            {
                return;
            }

            _lastAutoRepairName = name;
            if (!ApplyToHero(hero, name, out var error))
            {
                if (!_autoRepairFailedLogged)
                {
                    _autoRepairFailedLogged = true;
                    GuildLog.Info($"[TBG NAMING] blank hero repair failed: {error}", showInGame: false);
                }

                return;
            }

            _autoRepairFailedLogged = false;
            GuildLog.Info($"[TBG NAMING] blank main hero named '{name}'.", showInGame: false);
            WriteResult("auto_repair", string.Empty, name, true, null);
        }

        public static bool ApplyToHero(Hero hero, string name, out string error)
        {
            error = null;
            if (hero == null)
            {
                error = "main hero is null";
                return false;
            }

            if (!ValidateName(name, out var normalized, out error))
            {
                return false;
            }

            try
            {
                hero.SetName(new TextObject(normalized), new TextObject(normalized));
                return true;
            }
            catch (Exception ex)
            {
                error = ex.Message;
                return false;
            }
        }

        public static DevCommandResult ApplyHeroNaming()
        {
            DebugLogger.Test($"Command: {ApplyCommand}");
            var before = GetCurrentHeroName();
            var name = LoadPreferredName();
            var hero = Hero.MainHero;
            if (hero == null)
            {
                var nullError = "main hero is null; load a campaign first";
                DebugLogger.Test($"FAIL - {nullError}");
                ForgeStatus.SetTest(ApplyCommand, "FAIL", nullError);
                EmitReceipt(false, before, name, nullError);
                return DevCommandResult.Failed;
            }

            if (!ApplyToHero(hero, name, out var error))
            {
                DebugLogger.Test($"FAIL - hero naming failed: {error}");
                ForgeStatus.SetTest(ApplyCommand, "FAIL", error);
                EmitReceipt(false, before, name, error);
                return DevCommandResult.Failed;
            }

            var after = GetCurrentHeroName();
            WriteResult("command", before, after, true, null);
            DebugLogger.Test($"PASS - main hero renamed from '{before}' to '{after}'.");
            ForgeStatus.SetTest(ApplyCommand, "PASS");
            EmitReceipt(true, before, after, null);
            return DevCommandResult.Success;
        }

        public static DevCommandResult ShowHeroNaming()
        {
            DebugLogger.Test($"Command: {ShowCommand}");
            var configured = LoadPreferredName();
            var current = GetCurrentHeroName();
            DebugLogger.Test(
                $"Hero naming: configured='{configured}', current='{current}', config='{ConfigPath}', blank={IsBlankName(current)}.");
            ForgeStatus.SetTest(ShowCommand, "PASS");
            return DevCommandResult.Success;
        }

        private static void EmitReceipt(bool passed, string before, string after, string error)
        {
            var lines = new List<string>
            {
                $"Configured hero name: {LoadPreferredName()}",
                $"Main hero name: '{before}' -> '{after}'"
            };
            if (!string.IsNullOrEmpty(error))
            {
                lines.Add($"Error: {error}");
            }

            NativeConsoleReceipt.EmitCert("HERO NAMING", ApplyCommand, lines, passed);
        }

        private static void WriteResult(string source, string before, string after, bool passed, string error)
        {
            try
            {
                var sb = new StringBuilder();
                sb.Append("{\n");
                sb.Append("  \"schema\": \"tbg.hero-naming-result.v1\",\n");
                sb.Append("  \"writtenUtc\": \"").Append(DateTime.UtcNow.ToString("o")).Append("\",\n");
                sb.Append("  \"source\": \"").Append(Escape(source)).Append("\",\n");
                sb.Append("  \"moduleVersionId\": \"").Append(typeof(HeroNamingService).Assembly.ManifestModule.ModuleVersionId).Append("\",\n");
                sb.Append("  \"before\": \"").Append(Escape(before)).Append("\",\n");
                sb.Append("  \"after\": \"").Append(Escape(after)).Append("\",\n");
                sb.Append("  \"passed\": ").Append(passed ? "true" : "false").Append(",\n");
                sb.Append("  \"error\": ").Append(error == null ? "null" : "\"" + Escape(error) + "\"").Append("\n");
                sb.Append("}\n");
                File.WriteAllText(ResultPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG NAMING] could not write {ResultFileName}: {ex.Message}", showInGame: false);
            }
        }

        private static string NormalizeName(string name)
        {
            return (name ?? string.Empty).Trim();
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }
    }
}
