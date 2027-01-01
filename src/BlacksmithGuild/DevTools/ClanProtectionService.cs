using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools.Reporting;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// Blocks native execution actions against the player's clan, companions, spouse,
    /// direct children, and player-owned party/caravan leaders. Toggle:
    /// tbg.protect_clan on|off|toggle|status. Report: BlacksmithGuild_ClanProtection.json.
    /// </summary>
    public static class ClanProtectionService
    {
        public const string NativeConsoleToggleCommand = "tbg.protect_clan";
        public const string ResultFileName = "BlacksmithGuild_ClanProtection.json";
        private const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.clanprotection";

        private static Harmony _harmony;
        private static bool _applied;
        private static string _detail = "idle";
        private static readonly List<string> _blocked = new List<string>();
        private static readonly List<string> _events = new List<string>();

        public static bool Enabled => DevToolsConfig.ProtectClanFromExecution;
        public static bool IsApplied => _applied;
        public static int BlockedCount => _blocked.Count;

        [CommandLineFunctionality.CommandLineArgumentFunction("protect_clan", "tbg")]
        public static string ProtectClanNativeConsoleCommand(List<string> arguments)
        {
            var action = arguments == null || arguments.Count == 0
                ? "status"
                : (arguments[0] ?? string.Empty).Trim().ToLowerInvariant();
            if (action.Length == 0)
            {
                action = "status";
            }

            if (action == "on" || action == "start" || action == "1")
            {
                DevToolsConfig.ProtectClanFromExecution = true;
                _detail = "on";
                RecordEvent("on");
                return "tbg.protect_clan: on (player clan, companions and caravans are protected from execution)";
            }

            if (action == "off" || action == "stop" || action == "0")
            {
                DevToolsConfig.ProtectClanFromExecution = false;
                _detail = "off";
                RecordEvent("off");
                return "tbg.protect_clan: off";
            }

            if (action == "toggle")
            {
                DevToolsConfig.ProtectClanFromExecution = !DevToolsConfig.ProtectClanFromExecution;
                _detail = DevToolsConfig.ProtectClanFromExecution ? "on" : "off";
                RecordEvent("toggle");
                return "tbg.protect_clan: " + (DevToolsConfig.ProtectClanFromExecution ? "on" : "off");
            }

            return "tbg.protect_clan: " + (DevToolsConfig.ProtectClanFromExecution ? "on" : "off")
                + ", patchApplied=" + (_applied ? "true" : "false")
                + ", blocked=" + _blocked.Count
                + " (" + _detail + ")";
        }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, NativeConsoleToggleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunConsoleCommand(string name, List<string> arguments, string source, out string detail)
        {
            if (!IsConsoleCommand(name))
            {
                detail = $"TBG backend command '{name}' is not recognized.";
                return false;
            }

            detail = ProtectClanNativeConsoleCommand(arguments);
            return true;
        }

        public static bool TryApply()
        {
            if (_applied)
            {
                return true;
            }

            try
            {
                var execution = AccessTools.Method(typeof(KillCharacterAction), "ApplyByExecution");
                var executionAfterMapEvent = AccessTools.Method(typeof(KillCharacterAction), "ApplyByExecutionAfterMapEvent");
                var prefix = AccessTools.Method(typeof(ClanProtectionService), nameof(ExecutionPrefix));
                if (execution == null || executionAfterMapEvent == null || prefix == null)
                {
                    _detail = "execution patch target not found";
                    DebugLogger.Test("[TBG PROTECT] execution patch target not found", showInGame: false);
                    return false;
                }

                _harmony = _harmony ?? new Harmony(HarmonyId);
                _harmony.Patch(execution, prefix: new HarmonyMethod(prefix));
                _harmony.Patch(executionAfterMapEvent, prefix: new HarmonyMethod(prefix));
                _applied = true;
                _detail = "execution patch applied";
                DebugLogger.Test("[TBG PROTECT] execution protection patch applied.", showInGame: false);
                WriteReport();
                return true;
            }
            catch (Exception ex)
            {
                _detail = "patch failed: " + ex.Message;
                DebugLogger.Test("[TBG PROTECT] patch failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        private static bool ExecutionPrefix(Hero victim, Hero executer, bool showNotification, bool isForced)
        {
            try
            {
                if (!DevToolsConfig.ProtectClanFromExecution || victim == null || !victim.IsAlive)
                {
                    return true;
                }

                if (!ShouldProtect(victim, out var reason))
                {
                    return true;
                }

                var victimName = SafeName(victim);
                var executerName = executer == null ? "unknown" : SafeName(executer);
                _blocked.Add(DateTime.UtcNow.ToString("o") + " blocked execution of " + victimName + " by " + executerName + " (" + reason + ")");
                if (_blocked.Count > 50)
                {
                    _blocked.RemoveAt(0);
                }

                _detail = "blocked execution of " + victimName + " (" + reason + ")";
                WriteReport();
                DebugLogger.Test("[TBG PROTECT] " + _detail, showInGame: false);
                InGameNotice.Success(ModDisplay.CompactLine("TBG Protect", victimName + " was saved from execution."));
                return false;
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG PROTECT] prefix failed; vanilla execution used: " + ex.Message, showInGame: false);
                return true;
            }
        }

        public static bool ShouldProtect(Hero victim, out string reason)
        {
            reason = null;
            if (victim == null || !victim.IsAlive)
            {
                return false;
            }

            var mainHero = Hero.MainHero;
            if (mainHero == null)
            {
                return false;
            }

            if (ReferenceEquals(victim, mainHero))
            {
                reason = "main hero";
                return true;
            }

            var playerClan = Clan.PlayerClan ?? mainHero.Clan;
            if (playerClan != null && ReferenceEquals(victim.Clan, playerClan))
            {
                reason = "player clan";
                return true;
            }

            if (victim.IsPlayerCompanion)
            {
                reason = "player companion";
                return true;
            }

            try
            {
                if (ReferenceEquals(victim, mainHero.Spouse)
                    || ReferenceEquals(mainHero, victim.Spouse)
                    || (mainHero.Children != null && mainHero.Children.Any(child => ReferenceEquals(child, victim))))
                {
                    reason = "family";
                    return true;
                }
            }
            catch
            {
            }

            try
            {
                if (playerClan?.Companions != null && playerClan.Companions.Any(c => ReferenceEquals(c, victim)))
                {
                    reason = "clan companion";
                    return true;
                }
            }
            catch
            {
            }

            try
            {
                foreach (var party in MobileParty.All)
                {
                    if (party == null)
                    {
                        continue;
                    }

                    var playerOwned = (playerClan != null && ReferenceEquals(party.ActualClan, playerClan))
                        || ReferenceEquals(party.Owner, mainHero);
                    if (playerOwned
                        && (ReferenceEquals(party.LeaderHero, victim) || ReferenceEquals(party.Owner, victim)))
                    {
                        reason = party.IsCaravan ? "player caravan" : "player party";
                        return true;
                    }
                }
            }
            catch
            {
            }

            return false;
        }

        private static string SafeName(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? (hero?.StringId ?? "hero") : name;
            }
            catch
            {
                return "hero";
            }
        }

        private static void RecordEvent(string text)
        {
            _events.Add(DateTime.UtcNow.ToString("o") + " " + text);
            if (_events.Count > 30)
            {
                _events.RemoveAt(0);
            }

            WriteReport();
        }

        private static void WriteReport()
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine("  \"schema\": \"tbg.clan-protection/v1\",");
                builder.AppendLine("  \"enabled\": " + (DevToolsConfig.ProtectClanFromExecution ? "true" : "false") + ",");
                builder.AppendLine("  \"patchApplied\": " + (_applied ? "true" : "false") + ",");
                builder.AppendLine("  \"detail\": \"" + Escape(_detail) + "\",");
                builder.AppendLine("  \"generatedUtc\": \"" + DateTime.UtcNow.ToString("o") + "\",");
                builder.AppendLine("  \"blocked\": " + FormatList(_blocked) + ",");
                builder.AppendLine("  \"events\": " + FormatList(_events));
                builder.AppendLine("}");
                File.WriteAllText(
                    Path.Combine(BasePath.Name, ResultFileName),
                    builder.ToString(),
                    new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG PROTECT] write report failed: " + ex.Message, showInGame: false);
            }
        }

        private static string FormatList(List<string> items)
        {
            if (items == null || items.Count == 0)
            {
                return "[]";
            }

            var builder = new StringBuilder();
            builder.Append("[");
            for (var i = 0; i < items.Count; i++)
            {
                if (i > 0)
                {
                    builder.Append(", ");
                }

                builder.Append("\"" + Escape(items[i]) + "\"");
            }

            builder.Append("]");
            return builder.ToString();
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
