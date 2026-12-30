using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.RegularExpressions;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.SaveSystem;

namespace BlacksmithGuild.DevTools.QuickStart
{
    // Reload resume pointer written by ForgeReload.cmd after it verified the operator save and
    // before it closed the game. On launch intent "continue" the main menu loads THIS save (the
    // campaign the operator saved before the reload close) instead of the disposable dev save.
    // The pointer is one-shot: it is deleted when the main menu acts on it.
    internal static class ResumeSaveService
    {
        public const string FileName = "BlacksmithGuild_ResumeSave.json";

        public static bool HasPendingPointer => FindExistingPointer() != null;

        public static bool TryTakePendingResume(out SaveGameFileInfo saveInfo, out string reason)
        {
            saveInfo = null;
            reason = "no_pending_resume";
            var pointer = FindExistingPointer();
            if (pointer == null)
            {
                return false;
            }

            string saveName = null;
            try
            {
                var json = File.ReadAllText(pointer);
                var match = Regex.Match(json, "\"saveName\"\\s*:\\s*\"(?<name>[^\"]+)\"", RegexOptions.IgnoreCase);
                if (match.Success)
                {
                    saveName = match.Groups["name"].Value;
                }
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG RELOADRESUME] resume pointer read failed ({pointer}): {ex.Message}", showInGame: false);
            }

            DeletePointers("resume pointer consumed");
            if (string.IsNullOrWhiteSpace(saveName))
            {
                reason = "pointer_missing_save_name";
                return false;
            }

            if (DevSaveResolver.IsDisposableSaveName(saveName)
                && !IsAutomationReloadSaveName(saveName))
            {
                // The reload resume accepts the automation-authored reload save
                // (TBG_AI_AUTHORED_Reload_*); other disposable/dev saves are rejected.
                reason = "pointer_points_to_disposable_save: " + saveName;
                return false;
            }

            try
            {
                saveInfo = MBSaveLoad.GetSaveFileWithName(saveName);
                if (saveInfo == null)
                {
                    reason = "resume_save_not_found: " + saveName;
                    return false;
                }

                reason = "pending_resume";
                return true;
            }
            catch (Exception ex)
            {
                reason = "resume_lookup_failed: " + ex.Message;
                saveInfo = null;
                return false;
            }
        }

        internal static bool IsAutomationReloadSaveName(string saveName)
        {
            return !string.IsNullOrWhiteSpace(saveName)
                && saveName.StartsWith(ReloadSaveService.AiReloadSavePrefix, StringComparison.OrdinalIgnoreCase);
        }

        private static string FindExistingPointer()
        {
            foreach (var path in GetPointerCandidatePaths())
            {
                try
                {
                    if (File.Exists(path))
                    {
                        return path;
                    }
                }
                catch
                {
                }
            }

            return null;
        }

        private static void DeletePointers(string reason)
        {
            foreach (var path in GetPointerCandidatePaths())
            {
                try
                {
                    if (File.Exists(path))
                    {
                        File.Delete(path);
                        GuildLog.Info($"[TBG RELOADRESUME] resume pointer deleted: path={path} reason={reason}", showInGame: false);
                    }
                }
                catch (Exception ex)
                {
                    GuildLog.Info($"[TBG RELOADRESUME] resume pointer delete failed: path={path} reason={ex.Message}", showInGame: false);
                }
            }
        }

        private static string[] GetPointerCandidatePaths()
        {
            var paths = new List<string>();
            var fromDll = TryResolveBannerlordRootFromDll();
            if (!string.IsNullOrEmpty(fromDll))
            {
                paths.Add(Path.Combine(fromDll, FileName));
            }

            paths.Add(Path.Combine(BasePath.Name, FileName));
            return paths.Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        }

        private static string TryResolveBannerlordRootFromDll()
        {
            try
            {
                var location = Assembly.GetExecutingAssembly().Location;
                if (string.IsNullOrEmpty(location))
                {
                    return null;
                }

                var moduleDir = Directory.GetParent(location)?.Parent?.FullName;
                var modulesDir = Directory.GetParent(moduleDir ?? string.Empty)?.FullName;
                if (modulesDir == null
                    || !string.Equals(Path.GetFileName(modulesDir), "Modules", StringComparison.OrdinalIgnoreCase))
                {
                    return null;
                }

                return Directory.GetParent(modulesDir)?.FullName;
            }
            catch
            {
                return null;
            }
        }
    }
}
