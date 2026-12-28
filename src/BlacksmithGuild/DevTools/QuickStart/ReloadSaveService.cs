using System;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using BlacksmithGuild.DevTools.Assistive;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools.QuickStart
{
    // Save-verified close for the restart-reload lifecycle (ForgeReload.cmd).
    // Verifies a fresh operator save, or creates and verifies an AI-authored save first,
    // writes BlacksmithGuild_ReloadSave.json, and only then requests a clean engine quit.
    public static class ReloadSaveService
    {
        public const string PrepareReloadCloseNowCommand = "PrepareReloadCloseNow";
        public const string FileName = "BlacksmithGuild_ReloadSave.json";
        public const string ArtifactSchema = "tbg.reload-save/v1";
        public const string AiReloadSavePrefix = DevSaveResolver.AiAuthoredSavePrefix + "Reload_";

        private static bool _saving;
        private static string _saveName;
        private static bool _aiSaveCreated;
        private static DateTime _saveStartedUtc;
        private static DateTime _requestedUtc;
        private static DateTime? _operatorThresholdUtc;
        private static AssistiveCommandInboxPayload _context;
        private static string _source;
        private static string _activeSaveSlotName;
        private static bool _operatorSaveReused;
        private static long _lastSize;
        private static DateTime _lastWriteUtc;
        private static int _stableTicks;
        private static DateTime _saveStartedAtFrameUtc;
        private static DateTime? _quitAfterUtc;
        private static bool _quitCalled;

        public static string LastFailReason { get; private set; }

        public static bool PrepareNow(AssistiveCommandInboxPayload context, string source = PrepareReloadCloseNowCommand)
        {
            LastFailReason = null;
            _context = context;
            _source = source;
            _quitCalled = false;
            _quitAfterUtc = null;
            _stableTicks = 0;
            _saving = false;
            _saveName = null;
            _aiSaveCreated = false;
            _operatorSaveReused = false;
            _requestedUtc = DateTime.UtcNow;

            GameSessionState.Refresh();
            GuildLog.Info($"[TBG RELOADSAVE] prepare requested (source={source}).", showInGame: false);

            if (Campaign.Current == null)
            {
                return Fail("campaign_not_loaded");
            }

            if (!GameSessionState.IsCampaignSessionReady)
            {
                return Fail("campaign_session_not_ready: " + GameSessionState.GetCommandReadyBlockDetail());
            }

            if (GameSessionState.IsMissionActiveForTrace())
            {
                return Fail("mission_active_let_operator_finish");
            }

            if (Campaign.Current.SaveHandler == null)
            {
                return Fail("save_handler_unavailable");
            }

            if (Campaign.Current.SaveHandler.IsSaving)
            {
                return Fail("save_in_progress");
            }

            _activeSaveSlotName = SafeGetActiveSaveSlotName();
            _operatorThresholdUtc = TryParseUtc(context?.RequestedUtc);

            var activeSlot = SaveIdentityReportService.NormalizeSaveSlotName(_activeSaveSlotName);
            if (!string.IsNullOrWhiteSpace(activeSlot))
            {
                var activePath = FindExistingSaveFilePath(activeSlot);
                if (activePath != null)
                {
                    var info = new FileInfo(activePath);
                    if (info.Length > 0
                        && _operatorThresholdUtc.HasValue
                        && info.LastWriteTimeUtc >= _operatorThresholdUtc.Value.AddSeconds(-2)
                        && info.LastWriteTimeUtc <= DateTime.UtcNow.AddSeconds(60))
                    {
                        _saveName = activeSlot;
                        _operatorSaveReused = true;
                        _aiSaveCreated = false;
                        _saving = false;
                        GuildLog.Info(
                            $"[TBG RELOADSAVE] operator save verified: '{activeSlot}' bytes={info.Length} " +
                            $"writtenUtc={info.LastWriteTimeUtc:o} thresholdUtc={_operatorThresholdUtc.Value:o}",
                            showInGame: false);
                        WriteArtifact(verified: true, failureReason: null, savePath: activePath);
                        _quitAfterUtc = DateTime.UtcNow.AddMilliseconds(750);
                        return true;
                    }
                }
            }

            var targetName = !string.IsNullOrWhiteSpace(activeSlot) && DevSaveResolver.IsAiAuthoredSaveName(activeSlot)
                ? activeSlot
                : AiReloadSavePrefix + DateTime.Now.ToString("yyyyMMdd_HHmmss", CultureInfo.InvariantCulture);

            if (!DevSaveResolver.IsAiAuthoredSaveName(targetName))
            {
                return Fail("target_name_not_ai_authored: " + targetName);
            }

            try
            {
                _saveName = targetName;
                _aiSaveCreated = true;
                _operatorSaveReused = false;
                _saveStartedUtc = DateTime.UtcNow;
                _saveStartedAtFrameUtc = _saveStartedUtc;
                _lastSize = -1;
                _lastWriteUtc = DateTime.MinValue;
                _stableTicks = 0;
                _saving = true;
                Campaign.Current.SaveHandler.SaveAs(targetName);
                GuildLog.Info(
                    $"[TBG RELOADSAVE] operator save not fresh; AI-authored save started: '{targetName}' " +
                    $"thresholdUtc={(_operatorThresholdUtc.HasValue ? _operatorThresholdUtc.Value.ToString("o") : "none")}",
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                _saving = false;
                return Fail(ex.Message);
            }
        }

        public static void Poll(float dt)
        {
            if (!_saving && !_quitAfterUtc.HasValue)
            {
                return;
            }

            try
            {
                if (_saving)
                {
                    PollSaving();
                }

                if (_quitAfterUtc.HasValue && !_quitCalled && DateTime.UtcNow >= _quitAfterUtc.Value)
                {
                    _quitCalled = true;
                    _quitAfterUtc = null;
                    GuildLog.Info("[TBG RELOADSAVE] save verified; requesting clean engine quit via Utilities.QuitGame().", showInGame: false);
                    TaleWorlds.Engine.Utilities.QuitGame();
                }
            }
            catch (Exception ex)
            {
                _saving = false;
                _quitAfterUtc = null;
                Fail("poll_failed: " + ex.Message);
            }
        }

        private static void PollSaving()
        {
            if (Campaign.Current == null || Campaign.Current.SaveHandler == null)
            {
                _saving = false;
                WriteFailure("campaign_unloaded_during_save");
                return;
            }

            if (Campaign.Current.SaveHandler.IsSaving)
            {
                if ((DateTime.UtcNow - _saveStartedUtc).TotalSeconds > 60)
                {
                    _saving = false;
                    WriteFailure("save_still_in_progress_timeout");
                }
                return;
            }

            var path = FindExistingSaveFilePath(_saveName);
            if (path == null)
            {
                if ((DateTime.UtcNow - _saveStartedUtc).TotalSeconds > 30)
                {
                    _saving = false;
                    WriteFailure("save_file_not_found_after_save");
                }
                return;
            }

            var info = new FileInfo(path);
            if (info.Length <= 0 || info.LastWriteTimeUtc < _saveStartedUtc.AddSeconds(-2))
            {
                if ((DateTime.UtcNow - _saveStartedUtc).TotalSeconds > 30)
                {
                    _saving = false;
                    WriteFailure("save_file_not_fresh_after_save");
                }
                return;
            }

            if (info.Length == _lastSize && info.LastWriteTimeUtc == _lastWriteUtc)
            {
                _stableTicks++;
            }
            else
            {
                _lastSize = info.Length;
                _lastWriteUtc = info.LastWriteTimeUtc;
                _stableTicks = 0;
            }

            var stableForMs = (DateTime.UtcNow - _saveStartedAtFrameUtc).TotalMilliseconds;
            if (_stableTicks < 2 || stableForMs < 300)
            {
                return;
            }

            var saveInfo = MBSaveLoad.GetSaveFileWithName(_saveName);
            if (saveInfo == null)
            {
                if ((DateTime.UtcNow - _saveStartedUtc).TotalSeconds > 30)
                {
                    _saving = false;
                    WriteFailure("save_registry_not_updated_after_save");
                }
                return;
            }

            _saving = false;
            GuildLog.Info(
                $"[TBG RELOADSAVE] AI-authored save verified: '{_saveName}' bytes={info.Length} " +
                $"writtenUtc={info.LastWriteTimeUtc:o}",
                showInGame: false);
            WriteArtifact(verified: true, failureReason: null, savePath: path);
            _quitAfterUtc = DateTime.UtcNow.AddMilliseconds(750);
        }

        private static void WriteFailure(string reason)
        {
            WriteArtifact(verified: false, failureReason: reason, savePath: null);
            Fail(reason);
        }

        private static void WriteArtifact(bool verified, string failureReason, string savePath)
        {
            try
            {
                var normalized = SaveIdentityReportService.NormalizeSaveSlotName(_saveName) ?? _saveName ?? string.Empty;
                long bytes = 0;
                var lastWriteUtc = (DateTime?)null;
                var sha256 = string.Empty;
                if (verified && !string.IsNullOrWhiteSpace(savePath) && File.Exists(savePath))
                {
                    var info = new FileInfo(savePath);
                    bytes = info.Length;
                    lastWriteUtc = info.LastWriteTimeUtc;
                    try
                    {
                        using (var stream = File.OpenRead(savePath))
                        using (var sha = SHA256.Create())
                        {
                            sha256 = BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", string.Empty).ToLowerInvariant();
                        }
                    }
                    catch
                    {
                        sha256 = string.Empty;
                    }
                }

                var process = System.Diagnostics.Process.GetCurrentProcess();
                var lastWriteIso = lastWriteUtc.HasValue ? lastWriteUtc.Value.ToString("o") : null;
                var thresholdIso = _operatorThresholdUtc.HasValue ? _operatorThresholdUtc.Value.ToString("o") : null;
                var saveFileName = string.IsNullOrWhiteSpace(normalized) ? null : normalized + ".sav";
                var quitMethod = verified ? "TaleWorlds.Engine.Utilities.QuitGame" : null;
                var json = new StringBuilder()
                    .AppendLine("{")
                    .AppendLine($"  \"schema\": \"{ArtifactSchema}\",")
                    .AppendLine($"  \"observedAtUtc\": \"{DateTime.UtcNow:o}\",")
                    .AppendLine($"  \"source\": \"{Escape(_source)}\",")
                    .AppendLine($"  \"commandId\": {JsonString(_context?.CommandId)},")
                    .AppendLine($"  \"runId\": {JsonString(_context?.RunId)},")
                    .AppendLine($"  \"correlationId\": {JsonString(_context?.CorrelationId)},")
                    .AppendLine($"  \"requestedUtc\": {JsonString(_context?.RequestedUtc)},")
                    .AppendLine($"  \"processId\": {process.Id},")
                    .AppendLine($"  \"processStartTimeUtc\": \"{process.StartTime.ToUniversalTime():o}\",")
                    .AppendLine($"  \"activeSaveSlotName\": {JsonString(_activeSaveSlotName)},")
                    .AppendLine($"  \"saveName\": {JsonString(normalized)},")
                    .AppendLine($"  \"saveFileName\": {JsonString(saveFileName)},")
                    .AppendLine($"  \"saveBytes\": {bytes},")
                    .AppendLine($"  \"saveLastWriteUtc\": {JsonString(lastWriteIso)},")
                    .AppendLine($"  \"saveSha256\": {JsonString(sha256)},")
                    .AppendLine($"  \"operatorSaveThresholdUtc\": {JsonString(thresholdIso)},")
                    .AppendLine($"  \"operatorSaveReused\": {(_operatorSaveReused ? "true" : "false")},")
                    .AppendLine($"  \"aiSaveCreated\": {(_aiSaveCreated ? "true" : "false")},")
                    .AppendLine($"  \"aiAuthoredName\": {(DevSaveResolver.IsAiAuthoredSaveName(normalized) ? "true" : "false")},")
                    .AppendLine($"  \"verified\": {(verified ? "true" : "false")},")
                    .AppendLine($"  \"quitQualified\": {(verified ? "true" : "false")},")
                    .AppendLine($"  \"quitMethod\": {JsonString(quitMethod)},")
                    .AppendLine($"  \"failureReason\": {JsonString(failureReason)}")
                    .AppendLine("}")
                    .ToString();

                File.WriteAllText(
                    Path.Combine(BasePath.Name, FileName),
                    json,
                    new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG RELOADSAVE] artifact write failed: {ex.Message}", showInGame: false);
            }
        }

        private static bool Fail(string reason)
        {
            LastFailReason = reason;
            GuildLog.Info($"[TBG RELOADSAVE] refused/failed: {reason}", showInGame: false);
            return false;
        }

        private static string SafeGetActiveSaveSlotName()
        {
            try
            {
                return MBSaveLoad.ActiveSaveSlotName;
            }
            catch
            {
                return null;
            }
        }

        private static DateTime? TryParseUtc(string value)
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                return null;
            }

            if (DateTime.TryParse(
                value.Trim(),
                CultureInfo.InvariantCulture,
                DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal,
                out var parsed))
            {
                return DateTime.SpecifyKind(parsed, DateTimeKind.Utc);
            }

            return null;
        }

        private static string GetGameSavesRoot()
        {
            return Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                "Mount and Blade II Bannerlord",
                "Game Saves");
        }

        private static string FindExistingSaveFilePath(string saveName)
        {
            var normalized = SaveIdentityReportService.NormalizeSaveSlotName(saveName);
            if (string.IsNullOrWhiteSpace(normalized))
            {
                return null;
            }

            var root = GetGameSavesRoot();
            var candidates = new[]
            {
                Path.Combine(root, normalized + ".sav"),
                Path.Combine(root, "Native", normalized + ".sav")
            };

            foreach (var candidate in candidates)
            {
                if (File.Exists(candidate))
                {
                    return candidate;
                }
            }

            return null;
        }

        private static string JsonString(string value) =>
            value == null ? "null" : "\"" + Escape(value) + "\"";

        private static string Escape(string value) =>
            (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"");
    }
}
