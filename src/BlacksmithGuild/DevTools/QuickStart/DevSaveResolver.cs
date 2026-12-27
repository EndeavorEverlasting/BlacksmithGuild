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
                    .OrderByDescending(info => IsAiAuthoredSaveName(info.Name))
                    .ThenByDescending(info => info.Name, StringComparer.OrdinalIgnoreCase)
                    .ToList();

                if (candidates.Count == 0)
                {
                    var names = MBSaveLoad.GetSaveFileNames()
                        ?.Where(IsDisposableSaveName)
                        .OrderByDescending(name => IsAiAuthoredSaveName(name))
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
                var candidates = aiCandidates.Count > 0 ? aiCandidates : allCandidates;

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
                var names = aiNames != null && aiNames.Count > 0
                    ? aiNames
                    : allNames?.Distinct(StringComparer.OrdinalIgnoreCase).ToList();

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
                && (saveName.StartsWith(DevSavePrefix, StringComparison.OrdinalIgnoreCase)
                    || saveName.StartsWith(LegacyDevSavePrefix, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(saveName, LegacyDevSaveName, StringComparison.OrdinalIgnoreCase));
        }
    }
}
