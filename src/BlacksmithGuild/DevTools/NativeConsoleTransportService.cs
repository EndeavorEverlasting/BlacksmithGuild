using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.PlayerKingdom;
using BlacksmithGuild.Trainer;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Hidden backend transport for native developer commands. Executes whitelisted
    /// Bannerlord CommandLineFunctionality commands inside the mod, without opening
    /// or focusing the visible RGL Command line console.
    /// </summary>
    public static class NativeConsoleTransportService
    {
        public const string RunCommand = "RunNativeConsoleCommands";
        public const string RequestFileName = "BlacksmithGuild_NativeConsole.json";
        public const string ResultFileName = "BlacksmithGuild_NativeConsoleResult.json";

        private static readonly string RequestPath =
            Path.Combine(BasePath.Name, RequestFileName);

        private static readonly string ResultPath =
            Path.Combine(BasePath.Name, ResultFileName);

        private static readonly HashSet<string> AllowedCommands =
            new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "config.cheat_mode",
                "campaign.add_gold_to_hero",
                "campaign.add_attribute_points_to_hero",
                "campaign.add_focus_points_to_hero",
                "campaign.set_skill_player",
                "campaign.set_food_of_settlement",
                "campaign.add_item_to_player_party",
                "campaign.add_troops",
                "campaign.add_prisoner",
                "campaign.heal_player_party",
                "campaign.add_crafting_materials",
                "campaign.unlock_all_crafting_pieces",
                "campaign.add_influence",
                "campaign.add_renown_to_clan"
            };

        public const string SetClanRenownCommand = "tbg.set_clan_renown";
        public const string SetClanTierCommand = "tbg.set_clan_tier";
        public const string TrainTroopsCommand = "tbg.train_troops";
        public const string TeleportToCommand = "tbg.teleport_to";
        public const string TeleportListCommand = "tbg.teleport_list";
        public const string TeleportBackCommand = "tbg.teleport_back";
        public const string TeleportCursorCommand = "tbg.teleport_cursor";
        public const string CursorTargetCommand = "tbg.cursor_target";
        public const string PinHideoutCommand = HideoutPinService.PinHideoutConsoleCommand;
        public const string GrantPartyPointsCommand = PartyPointGrantService.GrantPartyPointsConsoleCommand;
        public const string SpawnTroopsCommand = TroopSpawnService.SpawnTroopsConsoleCommand;
        public const string FoundKingdomCommand = PlayerKingdomService.FoundKingdomConsoleCommand;
        public const string OperateAsKingdomCommand = PlayerKingdomService.OperateAsKingdomConsoleCommand;

        private const int MaxCommandsPerRequest = 64;
        private const int MaxCommandLength = 512;

        public static string LastFailReason { get; private set; }
        public static string LastBlockedReason { get; private set; }

        public static bool CanUseNativeConsoleSurface(out string reason)
        {
            reason = null;
            if (!GameSessionState.IsCampaignLoaded)
            {
                reason = "campaign_not_loaded";
                return false;
            }

            if (!GameSessionState.IsMainHeroReady)
            {
                reason = "main_hero_not_ready";
                return false;
            }

            if (GameSessionState.IsMissionActiveForTrace())
            {
                reason = "mission_active";
                return false;
            }

            var activeState = GameSessionState.GetActiveStateName();
            var surface = GameSessionState.ReadinessSurface;
            if (string.Equals(activeState, "MapState", StringComparison.Ordinal)
                || string.Equals(activeState, "CharacterDeveloperState", StringComparison.Ordinal)
                || string.Equals(surface, ReadinessSurfaceKinds.MapSurface, StringComparison.Ordinal))
            {
                return true;
            }

            reason = $"console_surface_blocked:{activeState}";
            return false;
        }

        public static bool HasPendingTeleportOnlyRequest()
        {
            return TryReadRequest(out _, out var commands, out _)
                && IsTeleportOnlyRequest(commands);
        }

        public static bool HasPendingSoundDeviceOnlyRequest()
        {
            return TryReadRequest(out _, out var commands, out _)
                && IsSoundDeviceOnlyRequest(commands);
        }

        public static bool CanUseSoundDeviceSurface(out string reason)
        {
            reason = null;
            if (!GameSessionState.IsCampaignLoaded)
            {
                reason = "campaign_not_loaded";
                return false;
            }

            if (!GameSessionState.IsMainHeroReady)
            {
                reason = "main_hero_not_ready";
                return false;
            }

            if (GameSessionState.IsMissionActiveForTrace())
            {
                reason = "mission_active";
                return false;
            }

            return true;
        }

        public static DevCommandResult RunNativeConsoleCommands()
        {
            LastFailReason = null;
            LastBlockedReason = null;

            if (!CanUseNativeConsoleSurface(out var blockedReason))
            {
                var probeCommands = new List<string>();
                var hasRequest = TryReadRequest(out _, out probeCommands, out _);
                string teleportBlockReason = null;
                var teleportAllowed = false;
                if (hasRequest
                    && (IsTeleportOnlyRequest(probeCommands) || IsHideoutPinOnlyRequest(probeCommands)))
                {
                    teleportAllowed = TeleportService.CanUseTeleportSurface(out teleportBlockReason);
                }

                string soundBlockReason = null;
                var soundAllowed = false;
                if (hasRequest && IsSoundDeviceOnlyRequest(probeCommands))
                {
                    soundAllowed = CanUseSoundDeviceSurface(out soundBlockReason);
                }

                if (!teleportAllowed && !soundAllowed)
                {
                    if (!string.IsNullOrWhiteSpace(teleportBlockReason))
                    {
                        blockedReason = teleportBlockReason;
                    }
                    else if (!string.IsNullOrWhiteSpace(soundBlockReason))
                    {
                        blockedReason = soundBlockReason;
                    }

                    LastBlockedReason = blockedReason;
                    var blockedDetail = $"Hidden console backend blocked: {blockedReason}";
                    WriteResult("Blocked", blockedDetail, null, null, 0, 0);
                    ForgeStatus.SetTest(RunCommand, "BLOCKED", blockedDetail);
                    InGameNotice.Fail(ModDisplay.CompactLine("TBG Console", blockedDetail));
                    DebugLogger.Test($"[TBG NATIVE-CONSOLE] {blockedDetail}", showInGame: false);
                    return DevCommandResult.Blocked;
                }
            }

            if (!TryReadRequest(out var source, out var commands, out var parseError))
            {
                LastFailReason = parseError;
                WriteResult("Failed", parseError, null, null, 0, commands?.Count ?? 0);
                ForgeStatus.SetTest(RunCommand, "FAIL", parseError);
                DebugLogger.Test($"[TBG NATIVE-CONSOLE] {parseError}", showInGame: false);
                return DevCommandResult.Failed;
            }

            var entries = new List<CommandResultEntry>();
            var executed = 0;
            string failure = null;

            foreach (var rawCommand in commands)
            {
                var command = (rawCommand ?? string.Empty).Trim();
                var entry = new CommandResultEntry { command = command };
                entries.Add(entry);

                if (command.Length == 0 || command.Length > MaxCommandLength || command.IndexOf('\n') >= 0 || command.IndexOf('\r') >= 0)
                {
                    entry.error = "invalid command text";
                    failure = $"Invalid command entry at index {entries.Count - 1}";
                    break;
                }

                var separator = command.IndexOf(' ');
                var name = separator < 0 ? command : command.Substring(0, separator);
                var argumentText = separator < 0 ? string.Empty : command.Substring(separator + 1);
                entry.name = name;
                entry.arguments = SplitArguments(argumentText);

                if (name.StartsWith("tbg.", StringComparison.OrdinalIgnoreCase))
                {
                    entry.found = true;
                    if (!TryRunTrainerCommand(name, entry.arguments, out var trainerDetail))
                    {
                        entry.error = trainerDetail;
                        failure = trainerDetail;
                        break;
                    }

                    entry.output = trainerDetail;
                    DebugLogger.Test($"[TBG NATIVE-CONSOLE] {trainerDetail}", showInGame: false);
                    executed++;
                    continue;
                }

                if (!AllowedCommands.Contains(name))
                {
                    entry.error = "command not whitelisted for hidden backend";
                    failure = $"Command '{name}' is not allowed by the hidden console backend.";
                    break;
                }

                try
                {
                    var found = false;
                    CommandLineFunctionality.CallFunction(name, entry.arguments, out found);
                    entry.found = found;
                    if (!found)
                    {
                        entry.error = "command not found in game command registry";
                        failure = $"Native command '{name}' was not found in the running game.";
                        break;
                    }

                    executed++;
                }
                catch (Exception ex)
                {
                    entry.error = ex.Message;
                    failure = $"Native command '{command}' failed: {ex.Message}";
                    break;
                }
            }

            var status = failure == null ? "Ok" : "Failed";
            var detail = failure ?? $"Executed {executed} hidden native console command(s).";
            WriteResult(status, detail, source, entries, executed, commands.Count);

            if (failure == null)
            {
                ForgeStatus.SetTest(RunCommand, "PASS", detail);
                InGameNotice.Success(
                    ModDisplay.CompactLine("TBG Console", $"{executed} command(s) applied (hidden backend).")
                );
                DebugLogger.Test($"[TBG NATIVE-CONSOLE] {detail}", showInGame: false);
                return DevCommandResult.Success;
            }

            LastFailReason = failure;
            ForgeStatus.SetTest(RunCommand, "FAIL", failure);
            DebugLogger.Test($"[TBG NATIVE-CONSOLE] {failure}", showInGame: false);
            return DevCommandResult.Failed;
        }

        private static bool TryRunTrainerCommand(string name, List<string> arguments, out string detail)
        {
            detail = null;
            if (BlacksmithGuild.DevTools.AutoCharacterBuild.CompanionProgressionParityService.IsConsoleCommand(name))
            {
                return BlacksmithGuild.DevTools.AutoCharacterBuild.CompanionProgressionParityService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (BlacksmithGuild.DevTools.AutoCharacterBuild.HeroArmorConfigurationService.IsConsoleCommand(name))
            {
                return BlacksmithGuild.DevTools.AutoCharacterBuild.HeroArmorConfigurationService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (BlacksmithGuild.Forge.WeaponSellComparisonService.IsConsoleCommand(name))
            {
                return BlacksmithGuild.Forge.WeaponSellComparisonService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (BlacksmithGuild.Forge.HighValueSpecificationService.IsConsoleCommand(name))
            {
                return BlacksmithGuild.Forge.HighValueSpecificationService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (ClanProtectionService.IsConsoleCommand(name))
            {
                return ClanProtectionService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (GranularActivityService.IsConsoleCommand(name))
            {
                return GranularActivityService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (PartyRescueService.IsConsoleCommand(name))
            {
                return PartyRescueService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (ThreatReportService.IsConsoleCommand(name))
            {
                return ThreatReportService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (LiveVerificationService.IsConsoleCommand(name))
            {
                return LiveVerificationService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (DynastySpawnService.IsConsoleCommand(name))
            {
                return DynastySpawnService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (ClanPatrol.ClanPatrolService.IsConsoleCommand(name))
            {
                return ClanPatrol.ClanPatrolService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (ClanPatrol.FriendlyClanService.IsConsoleCommand(name))
            {
                return ClanPatrol.FriendlyClanService.TryRunConsoleCommand(name, arguments, "console." + name, out detail);
            }

            if (SoundDeviceService.IsConsoleCommand(name))
            {
                return SoundDeviceService.TryRunFromArguments(arguments, "console." + name, out detail);
            }

            if (string.Equals(name, GrantPartyPointsCommand, StringComparison.OrdinalIgnoreCase))
            {
                return PartyPointGrantService.TryRunFromArguments(arguments, "console." + name, out detail);
            }

            if (string.Equals(name, SpawnTroopsCommand, StringComparison.OrdinalIgnoreCase))
            {
                return TroopSpawnService.TryRunFromArguments(arguments, "console." + name, out detail);
            }

            if (SettlementDefenseService.IsDefenseCommand(name))
            {
                return SettlementDefenseService.TryRunFromArguments(name, arguments, "console." + name, out detail);
            }

            if (PlayerKingdomService.IsPlayerKingdomCommand(name))
            {
                return PlayerKingdomService.TryRunFromArguments(name, arguments, "console." + name, out detail);
            }

            if (string.Equals(name, TrainTroopsCommand, StringComparison.OrdinalIgnoreCase))
            {
                if (arguments != null && arguments.Exists(a => !string.IsNullOrWhiteSpace(a)))
                {
                    detail = $"Command '{name}' takes no arguments.";
                    return false;
                }

                return TroopLevelingService.TryTrainTroops(out detail);
            }

            if (string.Equals(name, BlacksmithGuild.Market.GoodsPriceWatchService.PriceTrendsConsoleCommand, StringComparison.OrdinalIgnoreCase))
            {
                detail = BlacksmithGuild.Market.GoodsPriceWatchService.PricesNativeConsoleCommand(arguments);
                return true;
            }

            if (string.Equals(name, BlacksmithGuild.Market.GoodsPriceWatchService.EconomyConsoleCommand, StringComparison.OrdinalIgnoreCase))
            {
                detail = BlacksmithGuild.Market.GoodsPriceWatchService.EconomyNativeConsoleCommand(arguments);
                return true;
            }

            if (string.Equals(name, TeleportToCommand, StringComparison.OrdinalIgnoreCase))
            {
                var target = arguments == null
                    ? string.Empty
                    : string.Join(" ", arguments.FindAll(a => !string.IsNullOrWhiteSpace(a)).ConvertAll(a => a.Trim()));
                if (string.IsNullOrWhiteSpace(target))
                {
                    detail = $"Command '{name}' needs a settlement or hero name or id argument.";
                    return false;
                }

                return TeleportService.TryTeleportTo(target, out detail);
            }

            if (string.Equals(name, TeleportListCommand, StringComparison.OrdinalIgnoreCase))
            {
                if (arguments != null && arguments.Exists(a => !string.IsNullOrWhiteSpace(a)))
                {
                    detail = $"Command '{name}' takes no arguments.";
                    return false;
                }

                return TeleportService.TryListSettlements(out detail);
            }

            if (string.Equals(name, TeleportBackCommand, StringComparison.OrdinalIgnoreCase))
            {
                if (arguments != null && arguments.Exists(a => !string.IsNullOrWhiteSpace(a)))
                {
                    detail = $"Command '{name}' takes no arguments.";
                    return false;
                }

                return TeleportService.TryTeleportBack(out detail);
            }

            if (string.Equals(name, TeleportCursorCommand, StringComparison.OrdinalIgnoreCase))
            {
                if (arguments != null && arguments.Exists(a => !string.IsNullOrWhiteSpace(a)))
                {
                    detail = $"Command '{name}' takes no arguments.";
                    return false;
                }

                return TeleportService.TryTeleportToCursor(TeleportService.TeleportCursorSource, out detail);
            }

            if (string.Equals(name, CursorTargetCommand, StringComparison.OrdinalIgnoreCase))
            {
                if (arguments != null && arguments.Exists(a => !string.IsNullOrWhiteSpace(a)))
                {
                    detail = $"Command '{name}' takes no arguments.";
                    return false;
                }

                return TeleportService.TryDescribeCursorTarget(out detail);
            }

            if (string.Equals(name, PinHideoutCommand, StringComparison.OrdinalIgnoreCase))
            {
                var target = arguments == null
                    ? string.Empty
                    : string.Join(" ", arguments.FindAll(a => !string.IsNullOrWhiteSpace(a)).ConvertAll(a => a.Trim()));
                return HideoutPinService.TryPinHideout(target, out detail);
            }

            if (!string.Equals(name, SetClanRenownCommand, StringComparison.OrdinalIgnoreCase)
                && !string.Equals(name, SetClanTierCommand, StringComparison.OrdinalIgnoreCase))
            {
                detail = $"TBG backend command '{name}' is not recognized.";
                return false;
            }

            if (arguments == null || arguments.Count != 1)
            {
                detail = $"Command '{name}' needs exactly one numeric argument.";
                return false;
            }

            if (string.Equals(name, SetClanRenownCommand, StringComparison.OrdinalIgnoreCase))
            {
                if (!float.TryParse(arguments[0], NumberStyles.Float, CultureInfo.InvariantCulture, out var target))
                {
                    detail = $"Command '{name}' needs a numeric renown target (got '{arguments[0]}').";
                    return false;
                }

                if (!ClanTierTrainerService.TrySetPlayerClanRenown(target, out detail))
                {
                    return false;
                }

                return true;
            }

            if (!int.TryParse(arguments[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out var tier))
            {
                detail = $"Command '{name}' needs a whole-number clan tier (got '{arguments[0]}').";
                return false;
            }

            return ClanTierTrainerService.TrySetPlayerClanTier(tier, out detail);
        }

        private static bool IsSoundDeviceOnlyRequest(List<string> commands)
        {
            if (commands == null || commands.Count == 0)
            {
                return false;
            }

            foreach (var raw in commands)
            {
                var command = (raw ?? string.Empty).Trim();
                if (command.Length == 0)
                {
                    return false;
                }

                var separator = command.IndexOf(' ');
                var name = separator < 0 ? command : command.Substring(0, separator);
                if (!SoundDeviceService.IsConsoleCommand(name))
                {
                    return false;
                }
            }

            return true;
        }

        private static bool IsHideoutPinOnlyRequest(List<string> commands)
        {
            if (commands == null || commands.Count != 1)
            {
                return false;
            }

            var command = (commands[0] ?? string.Empty).Trim();
            var separator = command.IndexOf(' ');
            var name = separator < 0 ? command : command.Substring(0, separator);
            return string.Equals(name, PinHideoutCommand, StringComparison.OrdinalIgnoreCase);
        }

        private static bool IsTeleportOnlyRequest(List<string> commands)
        {
            if (commands == null || commands.Count == 0)
            {
                return false;
            }

            foreach (var raw in commands)
            {
                var command = (raw ?? string.Empty).Trim();
                if (command.Length == 0)
                {
                    return false;
                }

                var separator = command.IndexOf(' ');
                var name = separator < 0 ? command : command.Substring(0, separator);
                if (!string.Equals(name, TeleportToCommand, StringComparison.OrdinalIgnoreCase)
                    && !string.Equals(name, TeleportListCommand, StringComparison.OrdinalIgnoreCase)
                    && !string.Equals(name, TeleportBackCommand, StringComparison.OrdinalIgnoreCase))
                {
                    return false;
                }
            }

            return true;
        }

        private static List<string> SplitArguments(string argumentText)
        {
            var arguments = new List<string>();
            if (string.IsNullOrWhiteSpace(argumentText))
            {
                return arguments;
            }

            foreach (var part in argumentText.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries))
            {
                arguments.Add(part);
            }

            return arguments;
        }

        private static bool TryReadRequest(
            out string source,
            out List<string> commands,
            out string error)
        {
            source = null;
            commands = new List<string>();
            error = null;

            try
            {
                if (!File.Exists(RequestPath))
                {
                    error = $"Hidden console request not found: {RequestPath}";
                    return false;
                }

                var json = File.ReadAllText(RequestPath);
                var sourceMatch = Regex.Match(
                    json,
                    "\"source\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"",
                    RegexOptions.IgnoreCase);
                if (sourceMatch.Success)
                {
                    source = Regex.Unescape(sourceMatch.Groups[1].Value);
                }

                var arrayMatch = Regex.Match(
                    json,
                    "\"commands\"\\s*:\\s*\\[(.*?)\\]",
                    RegexOptions.IgnoreCase | RegexOptions.Singleline);
                if (!arrayMatch.Success)
                {
                    error = "Hidden console request has no commands array.";
                    return false;
                }

                foreach (Match match in Regex.Matches(
                    arrayMatch.Groups[1].Value,
                    "\"((?:\\\\.|[^\"\\\\])*)\""))
                {
                    commands.Add(Regex.Unescape(match.Groups[1].Value));
                }

                if (commands.Count == 0)
                {
                    error = "Hidden console request has zero commands.";
                    return false;
                }

                if (commands.Count > MaxCommandsPerRequest)
                {
                    error = $"Hidden console request has too many commands ({commands.Count} > {MaxCommandsPerRequest}).";
                    return false;
                }

                return true;
            }
            catch (Exception ex)
            {
                error = $"Could not read hidden console request: {ex.Message}";
                return false;
            }
        }

        private static void WriteResult(
            string status,
            string detail,
            string source,
            List<CommandResultEntry> entries,
            int executed,
            int requested)
        {
            try
            {
                var builder = new StringBuilder();
                builder.Append("{");
                builder.Append($"\"schema\":\"tbg.native-console.result/v1\",");
                builder.Append($"\"status\":\"{Escape(status)}\",");
                builder.Append($"\"detail\":\"{Escape(detail ?? string.Empty)}\",");
                builder.Append($"\"source\":\"{Escape(source ?? string.Empty)}\",");
                builder.Append($"\"generatedUtc\":\"{DateTime.UtcNow:o}\",");
                builder.Append($"\"executedCount\":{executed},");
                builder.Append($"\"requestedCount\":{requested},");
                builder.Append("\"commands\":[");
                if (entries != null)
                {
                    for (var i = 0; i < entries.Count; i++)
                    {
                        if (i > 0) builder.Append(",");
                        var entry = entries[i];
                        builder.Append("{");
                        builder.Append($"\"command\":\"{Escape(entry.command ?? string.Empty)}\",");
                        builder.Append($"\"name\":\"{Escape(entry.name ?? string.Empty)}\",");
                        builder.Append("\"arguments\":[");
                        if (entry.arguments != null)
                        {
                            for (var a = 0; a < entry.arguments.Count; a++)
                            {
                                if (a > 0) builder.Append(",");
                                builder.Append($"\"{Escape(entry.arguments[a] ?? string.Empty)}\"");
                            }
                        }
                        builder.Append("],");
                        builder.Append($"\"found\":{(entry.found ? "true" : "false")},");
                        builder.Append($"\"error\":\"{Escape(entry.error ?? string.Empty)}\",");
                        builder.Append($"\"output\":\"{Escape(entry.output ?? string.Empty)}\"");
                        builder.Append("}");
                    }
                }
                builder.Append("]}");
                File.WriteAllText(ResultPath, builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG NATIVE-CONSOLE] Failed to write result: {ex.Message}", showInGame: false);
            }
        }

        private static string Escape(string value) =>
            (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n")
                .Replace("\t", "\\t");

        private sealed class CommandResultEntry
        {
            public string command;
            public string name;
            public List<string> arguments;
            public bool found;
            public string error;
            public string output;
        }
    }
}
