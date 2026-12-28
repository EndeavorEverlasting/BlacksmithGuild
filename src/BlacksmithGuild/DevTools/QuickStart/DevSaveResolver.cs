using System;
using System.Linq;
using TaleWorlds.Core;
using TaleWorlds.SaveSystem;

namespace BlacksmithGuild.DevTools.QuickStart
{
    public static class DevSaveResolver
    {
        public const string AiAuthoredSavePrefix = "TBG_AI_AUTHORED_";
        public const string DevSavePrefix = AiAuthoredSavePrefix + "DevStart";
        public const string LegacyDevSavePrefix = "BlacksmithGuild_DevStart";
        public const string LegacyDevSaveName = "BlacksmithGuildDevStart";

        public static bool IsAiAuthoredSaveName(string saveName)
        {
            return !string.IsNullOrWhiteSpace(saveName)
                && saveName.StartsWith(AiAuthoredSavePrefix, StringComparison.OrdinalIgnoreCase);
        }

        public static string EnsureAiAuthoredSaveName(string saveName)
        {
            if (string.IsNullOrWhiteSpace(saveName))
            {
                return AiAuthoredSavePrefix + "Save";
            }

            var trimmed = saveName.Trim();
            if (IsAiAuthoredSaveName(trimmed))
            {
                return trimmed;
            }

            return AiAuthoredSavePrefix + trimmed;
        }

        public static bool TryGetLatest(out SaveGameFileInfo saveInfo)
        {
            saveInfo = null;

            try
            {
                var candidates = MBSaveLoad.GetSaveFiles(info =>
                        info != null
                        && !string.IsNullOrEmpty(info.Name)
                        && IsDisposableSaveName(info.Name))
                    .OrderByDescending(info => GetSaveWriteTimeUtc(info.Name))
                    .ThenByDescending(info => IsAiAuthoredSaveName(info.Name))
                    .ThenByDescending(info => info.Name, StringComparer.OrdinalIgnoreCase)
                    .ToList();

                if (candidates.Count == 0)
                {
                    var names = MBSaveLoad.GetSaveFileNames()
                        ?.Where(IsDisposableSaveName)
                        .OrderByDescending(name => GetSaveWriteTimeUtc(name))
                        .ThenByDescending(name => IsAiAuthoredSaveName(name))
                        .ThenByDescending(name => name, StringComparer.OrdinalIgnoreCase)
                        .ToList();

                    if (names == null || names.Count == 0)
                    {
                        return false;
                    }

                    saveInfo = MBSaveLoad.GetSaveFileWithName(names[0]);
                    return saveInfo != null;
                }

                saveInfo = candidates[0];
                return saveInfo != null;
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG QUICKSTART] dev save lookup failed: {ex.Message}", showInGame: false);
                return false;
            }
        }

        public static bool TryGetUnique(out SaveGameFileInfo saveInfo)
        {
            saveInfo = null;

            try
            {
                var allCandidates = MBSaveLoad.GetSaveFiles(info =>
                        info != null
                        && !string.IsNullOrEmpty(info.Name)
                        && IsDisposableSaveName(info.Name))
                    .ToList();
                var aiCandidates = allCandidates.Where(info => IsAiAuthoredSaveName(info.Name)).ToList();
                if (aiCandidates.Count > 0)
                {
                    // Continue always resumes the newest AI-authored save (by write time, then name).
                    // Human saves are never candidates; legacy DevStart saves are used only when no AI-authored save exists.
                    saveInfo = aiCandidates
                        .OrderByDescending(info => GetSaveWriteTimeUtc(info.Name))
                        .ThenByDescending(info => info.Name, StringComparer.OrdinalIgnoreCase)
                        .FirstOrDefault();
                    return saveInfo != null;
                }

                var candidates = allCandidates;

                if (candidates.Count > 1)
                {
                    GuildLog.Info(
                        $"[TBG QUICKSTART] dev save auto-load blocked: expected one {DevSavePrefix}* or legacy disposable save, found {candidates.Count}.",
                        showInGame: false);
                    return false;
                }

                if (candidates.Count == 1)
                {
                    saveInfo = candidates[0];
                    return true;
                }

                var allNames = MBSaveLoad.GetSaveFileNames()
                    ?.Where(IsDisposableSaveName)
                    .ToList();
                var aiNames = allNames == null
                    ? null
                    : allNames.Where(IsAiAuthoredSaveName).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                if (aiNames != null && aiNames.Count > 0)
                {
                    var newestName = aiNames
                        .OrderByDescending(name => GetSaveWriteTimeUtc(name))
                        .ThenByDescending(name => name, StringComparer.OrdinalIgnoreCase)
                        .FirstOrDefault();
                    saveInfo = string.IsNullOrWhiteSpace(newestName) ? null : MBSaveLoad.GetSaveFileWithName(newestName);
                    return saveInfo != null;
                }

                var names = allNames?.Distinct(StringComparer.OrdinalIgnoreCase).ToList();

                if (names == null || names.Count != 1)
                {
                    if (names != null && names.Count > 1)
                    {
                        GuildLog.Info(
                            $"[TBG QUICKSTART] dev save auto-load blocked: expected one {DevSavePrefix}* or legacy disposable save, found {names.Count}.",
                            showInGame: false);
                    }

                    return false;
                }

                saveInfo = MBSaveLoad.GetSaveFileWithName(names[0]);
                return saveInfo != null;
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG QUICKSTART] unique dev save lookup failed: {ex.Message}", showInGame: false);
                return false;
            }
        }

        public static bool IsDisposableSaveName(string saveName)
        {
            return !string.IsNullOrWhiteSpace(saveName)
                && (IsAiAuthoredSaveName(saveName)
                    || saveName.StartsWith(DevSavePrefix, StringComparison.OrdinalIgnoreCase)
                    || saveName.StartsWith(LegacyDevSavePrefix, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(saveName, LegacyDevSaveName, StringComparison.OrdinalIgnoreCase));
        }

        public static DateTime GetSaveWriteTimeUtc(string saveName)
        {
            try
            {
                var normalized = (saveName ?? string.Empty).Trim();
                if (normalized.Length == 0)
                {
                    return DateTime.MinValue;
                }

                if (normalized.EndsWith(".sav", StringComparison.OrdinalIgnoreCase))
                {
                    normalized = normalized.Substring(0, normalized.Length - 4);
                }

                var root = System.IO.Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                    "Mount and Blade II Bannerlord",
                    "Game Saves");
                var direct = System.IO.Path.Combine(root, normalized + ".sav");
                if (System.IO.File.Exists(direct))
                {
                    return System.IO.File.GetLastWriteTimeUtc(direct);
                }

                var baseName = System.IO.Path.GetFileName(normalized);
                var native = System.IO.Path.Combine(root, "Native", baseName + ".sav");
                if (System.IO.File.Exists(native))
                {
                    return System.IO.File.GetLastWriteTimeUtc(native);
                }
            }
            catch
            {
            }

            return DateTime.MinValue;
        }
    }
}
