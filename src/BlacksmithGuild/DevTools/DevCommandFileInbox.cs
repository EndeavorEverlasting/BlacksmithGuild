using BlacksmithGuild.DevTools.Assistive;
using BlacksmithGuild.DevTools.Automation;
using BlacksmithGuild.DevTools.QuickStart;
using BlacksmithGuild.DevTools.Reporting;
using System;
using System.IO;
using System.Text.RegularExpressions;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools
{
    public static class DevCommandFileInbox
    {
        private static readonly string InboxPath =
            Path.Combine(BasePath.Name, "BlacksmithGuild_CommandInbox.json");

        private static readonly string AckPath =
            Path.Combine(BasePath.Name, "BlacksmithGuild_CommandAck.json");

        private static long _lastSeenWriteTicks = -1;
        private static int _lastSeenSequence = -1;
        private static bool _loggedWaitingForHero;

        public static void Poll()
        {
            if (!DevToolsConfig.DevToolsEnabled)
            {
                return;
            }

            if (MapTransitionGuard.ShouldDeferHeavyCampaignTouch())
            {
                if (TryPollDeferredTeleportRequest())
                {
                    return;
                }

                RuntimeTrace.LogDeferOnce(
                    "inbox_sync_forge",
                    "DevCommandFileInbox",
                    "SyncForgeStatus",
                    MapTransitionGuard.GetDeferReason());
                return;
            }

            RuntimeTrace.RunSafe("DevCommandFileInbox", "SyncForgeStatus", () => GameSessionState.SyncForgeStatus());

            AssistReadinessEvaluator.ApplyInboxAndAssistFlags();
            // The reload close request (auto-save + clean quit) is accepted on any screen,
            // including during a battle/mission where normal inbox polling is off.
            var reloadCloseRequested = HasPendingReloadCloseRequest();
            var allowNativeConsoleOnly = false;
            if (!GameSessionState.CanPollFileInbox)
            {
                var nativeConsoleSurfaceAllowed = NativeConsoleTransportService.CanUseNativeConsoleSurface(out _);
                var teleportMenuSurfaceAllowed = TeleportService.CanUseTeleportSurface(out _)
                    && NativeConsoleTransportService.HasPendingTeleportOnlyRequest();
                var soundDeviceSurfaceAllowed = NativeConsoleTransportService.CanUseSoundDeviceSurface(out _)
                    && NativeConsoleTransportService.HasPendingSoundDeviceOnlyRequest();
                if (!nativeConsoleSurfaceAllowed && !teleportMenuSurfaceAllowed && !soundDeviceSurfaceAllowed && !reloadCloseRequested)
                {
                    if (GameSessionState.IsCampaignLoaded && !GameSessionState.IsMainHeroReady && !_loggedWaitingForHero)
                    {
                        _loggedWaitingForHero = true;
                        DebugLogger.Test("[TBG INBOX] waiting: MainHero not ready", showInGame: false);
                    }

                    return;
                }

                allowNativeConsoleOnly = !reloadCloseRequested;
            }

            if (CampaignSetupStateTracker.IsMapLoadTransitionWindow
                && !reloadCloseRequested)
            {
                return;
            }

            _loggedWaitingForHero = false;

            try
            {
                if (!File.Exists(InboxPath))
                {
                    return;
                }

                var writeTicks = File.GetLastWriteTimeUtc(InboxPath).Ticks;
                if (writeTicks == _lastSeenWriteTicks)
                {
                    return;
                }

                var json = File.ReadAllText(InboxPath);
                if (!TryParseInbox(json, out var sequence, out var command, out var source))
                {
                    return;
                }

                if (allowNativeConsoleOnly
                    && !string.Equals(command, NativeConsoleTransportService.RunCommand, StringComparison.Ordinal)
                    && !string.Equals(command, ReloadSaveService.PrepareReloadCloseNowCommand, StringComparison.Ordinal))
                {
                    return;
                }

                AssistiveCommandInboxPayload.TryParseFromJson(json, out var payload);

                if (sequence <= _lastSeenSequence && _lastSeenSequence >= 0)
                {
                    _lastSeenWriteTicks = writeTicks;
                    return;
                }

                _lastSeenWriteTicks = writeTicks;
                _lastSeenSequence = sequence;

                var commandSource = string.IsNullOrWhiteSpace(source) ? "file-inbox" : source;
                var result = DevCommandBus.TryRun(command, commandSource, sequence: sequence, payload: payload);
                WriteAck(sequence, command, result.ToString(), commandSource, payload);
                EmitCommandCheckpoint(sequence, command, result.ToString(), payload);
                TryClearInboxAfterConsume(sequence, command, result);
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG INBOX] Failed to read command inbox: {ex.Message}", showInGame: false);
            }
        }

        public static bool PollDeferredTeleport()
        {
            return TryPollDeferredTeleportRequest();
        }

        public static bool HasPendingReloadCloseRequest()
        {
            var command = TryPeekInboxCommand();
            return string.Equals(
                command,
                ReloadSaveService.PrepareReloadCloseNowCommand,
                StringComparison.Ordinal);
        }

        private static string TryPeekInboxCommand()
        {
            try
            {
                if (!File.Exists(InboxPath))
                {
                    return null;
                }

                var json = File.ReadAllText(InboxPath);
                return TryParseInbox(json, out _, out var command, out _) ? command : null;
            }
            catch
            {
                return null;
            }
        }

        private static bool TryPollDeferredTeleportRequest()
        {
            try
            {
                if (!TeleportService.CanUseTeleportSurface(out _))
                {
                    return false;
                }

                if (!NativeConsoleTransportService.HasPendingTeleportOnlyRequest())
                {
                    return false;
                }

                if (!File.Exists(InboxPath))
                {
                    return false;
                }

                var writeTicks = File.GetLastWriteTimeUtc(InboxPath).Ticks;
                if (writeTicks == _lastSeenWriteTicks)
                {
                    return false;
                }

                var json = File.ReadAllText(InboxPath);
                if (!TryParseInbox(json, out var sequence, out var command, out var source)
                    || !string.Equals(command, NativeConsoleTransportService.RunCommand, StringComparison.Ordinal))
                {
                    return false;
                }

                if (sequence <= _lastSeenSequence && _lastSeenSequence >= 0)
                {
                    _lastSeenWriteTicks = writeTicks;
                    return true;
                }

                if (CampaignSetupStateTracker.IsMapLoadTransitionWindow)
                {
                    return false;
                }

                _lastSeenWriteTicks = writeTicks;
                _lastSeenSequence = sequence;
                AssistiveCommandInboxPayload.TryParseFromJson(json, out var payload);
                var commandSource = string.IsNullOrWhiteSpace(source) ? "file-inbox" : source;
                var result = DevCommandBus.TryRun(command, commandSource, sequence: sequence, payload: payload);
                WriteAck(sequence, command, result.ToString(), commandSource, payload);
                EmitCommandCheckpoint(sequence, command, result.ToString(), payload);
                TryClearInboxAfterConsume(sequence, command, result);
                return true;
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG INBOX] Failed to read teleport inbox request: {ex.Message}", showInGame: false);
                return false;
            }
        }

        private static void TryClearInboxAfterConsume(int sequence, string command, DevCommandResult result)
        {
            try
            {
                if (File.Exists(InboxPath))
                {
                    File.Delete(InboxPath);
                }

                _lastSeenWriteTicks = -1;
                DebugLogger.Test(
                    $"[TBG INBOX] consumed sequence={sequence} command={command} result={result}; inbox cleared",
                    showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test(
                    $"[TBG INBOX] consumed sequence={sequence} command={command} result={result}; inbox delete failed: {ex.Message}",
                    showInGame: false);
            }
        }

        private static void WriteAck(
            int sequence,
            string command,
            string result,
            string source,
            AssistiveCommandInboxPayload payload)
        {
            try
            {
                var ackUtc = DateTime.UtcNow.ToString("o");
                var json =
                    "{" +
                    $"\"sequence\": {sequence}," +
                    $"\"command\": \"{Escape(command)}\"," +
                    $"\"result\": \"{Escape(result)}\"," +
                    $"\"source\": \"{Escape(source)}\"," +
                    $"\"commandId\": {JsonString(payload?.CommandId)}," +
                    $"\"runId\": {JsonString(payload?.RunId)}," +
                    $"\"correlationId\": {JsonString(payload?.CorrelationId)}," +
                    $"\"requestedUtc\": {JsonString(payload?.RequestedUtc)}," +
                    $"\"ackUtc\": \"{ackUtc}\"," +
                    $"\"time\": \"{ackUtc}\"" +
                    "}";
                File.WriteAllText(AckPath, json);
            }
            catch
            {
            }
        }

        private static void EmitCommandCheckpoint(
            int sequence,
            string command,
            string result,
            AssistiveCommandInboxPayload payload)
        {
            var checkpointName = default(string);
            if (!string.IsNullOrEmpty(command)
                && command.IndexOf("Probe", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                checkpointName = AutomationCheckpointEvent.ProbeAck;
            }
            else if (!string.IsNullOrEmpty(command)
                && (command.IndexOf("Travel", StringComparison.OrdinalIgnoreCase) >= 0
                    || command.IndexOf("Execute", StringComparison.OrdinalIgnoreCase) >= 0))
            {
                checkpointName = AutomationCheckpointEvent.ExecuteAck;
            }
            else if (!string.IsNullOrEmpty(command)
                && command.IndexOf("Toggle", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                checkpointName = AutomationCheckpointEvent.ToggleReceived;
            }

            if (string.IsNullOrEmpty(checkpointName))
            {
                return;
            }

            AutomationUserMessageService.Checkpoint(
                checkpointName,
                null,
                phase: "command",
                reason: result,
                detailsJson: "{\"sequence\":" + sequence
                    + ",\"command\":\"" + Escape(command) + "\""
                    + ",\"commandId\":" + JsonString(payload?.CommandId)
                    + ",\"correlationId\":" + JsonString(payload?.CorrelationId)
                    + "}");
        }

        private static bool TryParseInbox(string json, out int sequence, out string command, out string source)
        {
            sequence = -1;
            command = null;
            source = null;

            if (string.IsNullOrWhiteSpace(json))
            {
                return false;
            }

            var sequenceMatch = Regex.Match(json, "\"sequence\"\\s*:\\s*(\\d+)", RegexOptions.IgnoreCase);
            if (sequenceMatch.Success)
            {
                int.TryParse(sequenceMatch.Groups[1].Value, out sequence);
            }

            var commandMatch = Regex.Match(json, "\"command\"\\s*:\\s*\"([^\"]+)\"", RegexOptions.IgnoreCase);
            if (!commandMatch.Success)
            {
                return false;
            }

            command = commandMatch.Groups[1].Value;

            var sourceMatch = Regex.Match(json, "\"source\"\\s*:\\s*\"([^\"]+)\"", RegexOptions.IgnoreCase);
            if (sourceMatch.Success)
            {
                source = sourceMatch.Groups[1].Value;
            }

            return !string.IsNullOrWhiteSpace(command);
        }

        private static string Escape(string value) =>
            (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");

        private static string JsonString(string value) =>
            value == null ? "null" : "\"" + Escape(value) + "\"";
    }
}
