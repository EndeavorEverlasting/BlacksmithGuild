using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.GameState;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.PlayerKingdom
{
    /// <summary>
    /// Lets an existing campaign clan become a kingdom through the vanilla
    /// KingdomManager.CreateKingdom path, then opens the Kingdom screen.
    /// Opt-in only. Entry points:
    ///   native console: tbg.found_kingdom, tbg.operate_as_kingdom
    ///   hotkey: Ctrl+Alt+N (OperateAsKingdom)
    ///   inbox commands: FoundPlayerKingdom, OperateAsKingdom
    /// </summary>
    public static class PlayerKingdomService
    {
        public const string FoundPlayerKingdomCommand = "FoundPlayerKingdom";
        public const string OperateAsKingdomCommand = "OperateAsKingdom";
        public const string FoundKingdomConsoleCommand = "tbg.found_kingdom";
        public const string OperateAsKingdomConsoleCommand = "tbg.operate_as_kingdom";
        public const string ConfigFileName = "BlacksmithGuild_Kingdom.json";
        public const string ResultFileName = "BlacksmithGuild_PlayerKingdom.json";
        public const string PlayerKingdomStringId = "tbg_player_kingdom";
        public const string DefaultKingdomNamePrefix = "Kingdom of ";
        public const int MaxKingdomNameLength = 60;

        private const string FoundUsage =
            "Founds a kingdom for the player clan through vanilla kingdom creation if it has none. " +
            "Optional name in BlacksmithGuild_Kingdom.json (\"kingdomName\"). " +
            "Writes BlacksmithGuild_PlayerKingdom.json.";

        private const string OperateUsage =
            "Founds a kingdom for the player clan if it has none, then opens the Kingdom screen. " +
            "Optional name in BlacksmithGuild_Kingdom.json (\"kingdomName\"). " +
            "Writes BlacksmithGuild_PlayerKingdom.json.";

        public static string ConfigPath => Path.Combine(BasePath.Name, ConfigFileName);
        public static string ResultPath => Path.Combine(BasePath.Name, ResultFileName);
        public static string LastFailReason { get; private set; }
        public static string LastSummary { get; private set; }
        private static string _requestSource;

        public static void SetRequestSource(string source)
        {
            _requestSource = source;
        }

        public static DevCommandResult FoundPlayerKingdom()
        {
            return Run(false, FoundPlayerKingdomCommand, TakeRequestSource(), requireConsoleSurface: false)
                ? DevCommandResult.Success
                : DevCommandResult.Failed;
        }

        public static DevCommandResult OperateAsKingdom()
        {
            return Run(true, OperateAsKingdomCommand, TakeRequestSource(), requireConsoleSurface: false)
                ? DevCommandResult.Success
                : DevCommandResult.Failed;
        }

        private static string TakeRequestSource()
        {
            var source = string.IsNullOrWhiteSpace(_requestSource) ? "command" : _requestSource;
            _requestSource = null;
            return source;
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("found_kingdom", "tbg")]
        public static string FoundKingdomNativeConsoleCommand(List<string> arguments)
        {
            if (HasArguments(arguments))
            {
                return $"Usage: {FoundKingdomConsoleCommand} (no arguments). {FoundUsage}";
            }

            return Run(false, FoundKingdomConsoleCommand, "console." + FoundKingdomConsoleCommand, requireConsoleSurface: true)
                ? LastSummary
                : $"Kingdom command failed: {LastFailReason ?? "unknown error"}";
        }

        [CommandLineFunctionality.CommandLineArgumentFunction("operate_as_kingdom", "tbg")]
        public static string OperateAsKingdomNativeConsoleCommand(List<string> arguments)
        {
            if (HasArguments(arguments))
            {
                return $"Usage: {OperateAsKingdomConsoleCommand} (no arguments). {OperateUsage}";
            }

            return Run(true, OperateAsKingdomConsoleCommand, "console." + OperateAsKingdomConsoleCommand, requireConsoleSurface: true)
                ? LastSummary
                : $"Kingdom command failed: {LastFailReason ?? "unknown error"}";
        }

        public static bool IsPlayerKingdomCommand(string name)
        {
            return string.Equals(name, FoundKingdomConsoleCommand, StringComparison.OrdinalIgnoreCase)
                || string.Equals(name, OperateAsKingdomConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunFromArguments(string name, List<string> arguments, string source, out string detail)
        {
            var openKingdomScreen = string.Equals(name, OperateAsKingdomConsoleCommand, StringComparison.OrdinalIgnoreCase);
            if (!openKingdomScreen && !string.Equals(name, FoundKingdomConsoleCommand, StringComparison.OrdinalIgnoreCase))
            {
                detail = $"Unknown kingdom command '{name}'.";
                return false;
            }

            if (HasArguments(arguments))
            {
                detail = $"Command '{name}' takes no arguments. " + (openKingdomScreen ? OperateUsage : FoundUsage);
                return false;
            }

            var effectiveSource = string.IsNullOrWhiteSpace(source) ? "console." + name : source;
            if (!Run(openKingdomScreen, name, effectiveSource, requireConsoleSurface: true))
            {
                detail = LastFailReason ?? "kingdom command failed";
                return false;
            }

            detail = LastSummary;
            return true;
        }

        private static bool Run(bool openKingdomScreen, string commandName, string source, bool requireConsoleSurface)
        {
            LastFailReason = null;
            LastSummary = null;
            DebugLogger.Test($"Command: {commandName}");
            var action = openKingdomScreen ? "operate" : "found";

            if (requireConsoleSurface && !NativeConsoleTransportService.CanUseNativeConsoleSurface(out var surfaceReason))
            {
                var blocked = $"console surface blocked: {surfaceReason}";
                return Fail(
                    action,
                    commandName,
                    source,
                    alreadyKingdom: false,
                    screenOpened: false,
                    error: blocked,
                    detail: blocked);
            }

            if (!TryEnsurePlayerKingdom(out var alreadyKingdom, out var detail))
            {
                return Fail(
                    action,
                    commandName,
                    source,
                    alreadyKingdom: false,
                    screenOpened: false,
                    error: detail,
                    detail: detail);
            }

            if (openKingdomScreen && !TryOpenKingdomScreen(out var screenError))
            {
                return Fail(
                    action,
                    commandName,
                    source,
                    alreadyKingdom,
                    screenOpened: false,
                    error: screenError,
                    detail: detail);
            }

            LastSummary = openKingdomScreen ? $"{detail}; Kingdom screen opened" : detail;
            WriteResult(
                action,
                alreadyKingdom,
                screenOpened: openKingdomScreen,
                passed: true,
                error: null,
                detail: LastSummary,
                commandName: commandName,
                source: source);
            DebugLogger.Test($"PASS - {LastSummary}");
            ForgeStatus.SetTest(commandName, "PASS", LastSummary);
            EmitReceipt(commandName, LastSummary, true);
            return true;
        }

        private static bool Fail(
            string action,
            string commandName,
            string source,
            bool alreadyKingdom,
            bool screenOpened,
            string error,
            string detail)
        {
            LastFailReason = error;
            WriteResult(action, alreadyKingdom, screenOpened, false, error, detail, commandName, source);
            ForceStatus(commandName, "FAIL", error);
            EmitReceipt(commandName, error, false);
            return false;
        }

        private static void ForceStatus(string commandName, string status, string message)
        {
            if (status == "FAIL" && !string.IsNullOrEmpty(message) && message.StartsWith("console surface blocked", StringComparison.Ordinal))
            {
                ForgeStatus.SetTest(commandName, "BLOCKED", message);
                DebugLogger.Test($"BLOCKED - {commandName}: {message}");
                return;
            }

            ForgeStatus.SetTest(commandName, status, message);
            DebugLogger.Test($"FAIL - {commandName}: {message}");
        }

        private static bool HasArguments(List<string> arguments)
        {
            return arguments != null && arguments.Exists(a => !string.IsNullOrWhiteSpace(a));
        }

        private static bool TryEnsurePlayerKingdom(out bool alreadyKingdom, out string detail)
        {
            alreadyKingdom = false;
            detail = null;
            try
            {
                var campaign = Campaign.Current;
                var clan = Clan.PlayerClan;
                if (campaign == null || clan == null || Hero.MainHero == null || campaign.KingdomManager == null)
                {
                    detail = "campaign or player clan is unavailable (load a campaign first)";
                    return false;
                }

                if (clan.Kingdom != null)
                {
                    alreadyKingdom = true;
                    detail = $"player clan already has a kingdom: {DescribeKingdom(clan.Kingdom)}";
                    return true;
                }

                var culture = ResolveCulture(clan);
                if (culture == null)
                {
                    detail = "player clan culture is unavailable";
                    return false;
                }

                var name = ResolveKingdomName(clan);
                var kingdom = campaign.KingdomManager.CreateKingdom(
                    new TextObject(name),
                    new TextObject(name),
                    culture,
                    clan,
                    null,
                    null,
                    new TextObject(name),
                    null,
                    PlayerKingdomStringId,
                    clan.Banner,
                    null,
                    null,
                    null,
                    null);

                if (kingdom == null || clan.Kingdom == null)
                {
                    detail = "vanilla KingdomManager.CreateKingdom did not attach a kingdom to the player clan";
                    return false;
                }

                var leader = kingdom.Leader;
                var leaderName = leader?.Name?.ToString() ?? "unknown";
                detail =
                    $"founded {DescribeKingdom(kingdom)} for clan {clan.Name}, culture {culture.StringId}, leader {leaderName}";
                return true;
            }
            catch (Exception ex)
            {
                detail = $"kingdom creation failed: {ex.Message}";
                return false;
            }
        }

        private static bool TryOpenKingdomScreen(out string error)
        {
            error = null;
            try
            {
                var gameStateManager = Game.Current?.GameStateManager ?? GameStateManager.Current;
                if (gameStateManager == null)
                {
                    error = "game state manager is unavailable";
                    return false;
                }

                var state = gameStateManager.CreateState<KingdomState>();
                if (state == null)
                {
                    error = "could not create the Kingdom screen state";
                    return false;
                }

                gameStateManager.PushState(state, 0);
                return true;
            }
            catch (Exception ex)
            {
                error = ex.Message;
                return false;
            }
        }

        private static CultureObject ResolveCulture(Clan clan)
        {
            return clan?.Culture ?? Hero.MainHero?.Culture ?? clan?.Leader?.Culture;
        }

        private static string ResolveKingdomName(Clan clan)
        {
            var configured = LoadConfiguredKingdomName();
            if (!string.IsNullOrWhiteSpace(configured))
            {
                return configured;
            }

            var clanName = clan?.Name?.ToString();
            if (string.IsNullOrWhiteSpace(clanName))
            {
                clanName = "the Player";
            }

            var name = DefaultKingdomNamePrefix + clanName;
            return name.Length > MaxKingdomNameLength ? name.Substring(0, MaxKingdomNameLength) : name;
        }

        private static string LoadConfiguredKingdomName()
        {
            try
            {
                if (!File.Exists(ConfigPath))
                {
                    return null;
                }

                var raw = File.ReadAllText(ConfigPath);
                var match = Regex.Match(
                    raw ?? string.Empty,
                    "\"kingdomName\"\\s*:\\s*\"([^\"]*)\"",
                    RegexOptions.IgnoreCase);
                if (!match.Success)
                {
                    return null;
                }

                var configured = match.Groups[1].Value.Trim();
                if (configured.Length > MaxKingdomNameLength)
                {
                    configured = configured.Substring(0, MaxKingdomNameLength);
                }

                return configured;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG KINGDOM] could not read {ConfigFileName}: {ex.Message}", showInGame: false);
                return null;
            }
        }

        private static string DescribeKingdom(Kingdom kingdom)
        {
            if (kingdom == null)
            {
                return "(none)";
            }

            var name = kingdom.Name?.ToString() ?? "(unnamed)";
            var id = string.IsNullOrEmpty(kingdom.StringId) ? "?" : kingdom.StringId;
            var rulingClan = kingdom.RulingClan?.Name?.ToString() ?? "?";
            return $"{name} [{id}] (ruling clan {rulingClan})";
        }

        private static void EmitReceipt(string command, string detail, bool passed)
        {
            var lines = new List<string> { detail ?? string.Empty };
            NativeConsoleReceipt.EmitCert("PLAYER KINGDOM", command, lines, passed);
        }

        private static void WriteResult(
            string action,
            bool alreadyKingdom,
            bool screenOpened,
            bool passed,
            string error,
            string detail,
            string commandName,
            string source)
        {
            try
            {
                var clan = Clan.PlayerClan;
                var kingdom = clan?.Kingdom;
                var sb = new StringBuilder();
                sb.Append("{\n");
                sb.Append("  \"schema\": \"tbg.player-kingdom-result.v1\",\n");
                sb.Append("  \"writtenUtc\": \"").Append(DateTime.UtcNow.ToString("o")).Append("\",\n");
                sb.Append("  \"action\": \"").Append(Escape(action)).Append("\",\n");
                sb.Append("  \"command\": ").Append(NullableString(commandName)).Append(",\n");
                sb.Append("  \"source\": ").Append(NullableString(source)).Append(",\n");
                sb.Append("  \"moduleVersionId\": \"").Append(typeof(PlayerKingdomService).Assembly.ManifestModule.ModuleVersionId).Append("\",\n");
                sb.Append("  \"clanName\": ").Append(NullableString(clan?.Name?.ToString())).Append(",\n");
                sb.Append("  \"kingdomName\": ").Append(NullableString(kingdom?.Name?.ToString())).Append(",\n");
                sb.Append("  \"kingdomStringId\": ").Append(NullableString(kingdom?.StringId)).Append(",\n");
                sb.Append("  \"kingdomCultureId\": ").Append(NullableString(kingdom?.Culture?.StringId)).Append(",\n");
                sb.Append("  \"rulingClan\": ").Append(NullableString(kingdom?.RulingClan?.Name?.ToString())).Append(",\n");
                sb.Append("  \"leader\": ").Append(NullableString(kingdom?.Leader?.Name?.ToString())).Append(",\n");
                sb.Append("  \"alreadyKingdom\": ").Append(alreadyKingdom ? "true" : "false").Append(",\n");
                sb.Append("  \"screenOpened\": ").Append(screenOpened ? "true" : "false").Append(",\n");
                sb.Append("  \"passed\": ").Append(passed ? "true" : "false").Append(",\n");
                sb.Append("  \"detail\": ").Append(NullableString(detail)).Append(",\n");
                sb.Append("  \"error\": ").Append(NullableString(error)).Append("\n");
                sb.Append("}\n");
                File.WriteAllText(ResultPath, sb.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG KINGDOM] could not write {ResultFileName}: {ex.Message}", showInGame: false);
            }
        }

        private static string NullableString(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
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
