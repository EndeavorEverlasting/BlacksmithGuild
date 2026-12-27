using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using BlacksmithGuild.DevTools.QuickStart;
using TaleWorlds.CampaignSystem;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.DevTools.AutoCharacterBuild
{
    /// <summary>
    /// Attaches to a character creation the player already started. It reads the game's rules at the
    /// current screen, records the picks already made, writes the live menu, and follows the route in
    /// the launch config for the menus that are still to come. It never starts a campaign and never
    /// advances a menu the route does not name.
    /// </summary>
    public static class CharacterCreationAttachService
    {
        public const string LiveFileName = "BlacksmithGuild_CharacterLive.json";
        public const string SavedFileName = "BlacksmithGuild_CharacterAttachSaved.json";
        private static readonly string LivePath = Path.Combine(BasePath.Name, LiveFileName);
        private static readonly string SavedPath = Path.Combine(BasePath.Name, SavedFileName);
        private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);
        private static float _accumulator;
        private static bool _rulesWritten;
        private static bool _campaignSeen;
        private static string _lastSignature;
        private static string _failure;
        private static float _pickDwell;
        private static float _stageDwell;
        private static string _stageDwellKey;
        private static bool _saveRequested;
        private static bool _saveWritten;
        private static bool _saveFailed;
        private static float _mapReadySeconds;
        private static string _saveName;
        private static readonly HashSet<string> LoggedOnce = new HashSet<string>(StringComparer.Ordinal);

        public static void ResetSession()
        {
            _rulesWritten = false;
            _campaignSeen = false;
            _lastSignature = null;
            _failure = null;
            _pickDwell = 0f;
            _stageDwell = 0f;
            _stageDwellKey = null;
            _saveRequested = false;
            _saveWritten = false;
            _saveFailed = false;
            _mapReadySeconds = 0f;
            _saveName = null;
            LoggedOnce.Clear();
        }

        public static void OnApplicationTick(float dt)
        {
            if (!CharacterBuildVariantConfigService.IsAttachMode)
            {
                return;
            }

            _accumulator += dt;
            if (_accumulator < 0.5f)
            {
                return;
            }

            _accumulator = 0f;
            try
            {
                Poll();
            }
            catch (Exception ex)
            {
                LogOnce("poll:" + ex.Message, $"[TBG ATTACH] poll failed: {ex.Message}");
            }
        }

        private static void Poll()
        {
            CharacterBuildVariantConfigService.TryReloadIfChanged();
            var config = CharacterBuildVariantConfigService.ActiveConfig;
            if (config == null)
            {
                return;
            }

            // The campaign object exists while the character creation state is still on top of it,
            // so creation wins and the campaign counts as running only after that state is gone.
            var stateType = CharacterCreationReflection.StateType;
            var activeState = stateType == null ? null : GameStateManager.Current?.ActiveState;
            if (activeState == null || activeState.GetType() != stateType)
            {
                if (Campaign.Current != null)
                {
                    if (!_campaignSeen)
                    {
                        _campaignSeen = true;
                        GuildLog.Info("[TBG ATTACH] character creation finished; the campaign is running.", showInGame: false);
                    }

                    TrySaveNamedGame(config);
                }

                return;
            }

            var manager = CharacterCreationReflection.GetActiveCharacterCreationManager();
            if (manager == null || !CharacterCreationReflection.HasNarrativeMenu(manager))
            {
                AdvanceCreation(config, activeState, manager);
                return;
            }

            if (!_rulesWritten)
            {
                CharacterRulesCapture.CaptureRules(manager, attach: true);
                _rulesWritten = true;
                GuildLog.Info(
                    $"[TBG ATTACH] rules captured from the live character creation at {CharacterCreationReflection.GetNarrativeMenuId(manager)}.",
                    showInGame: false);
            }

            var menuId = CharacterCreationReflection.GetNarrativeMenuId(manager);
            var offered = CharacterCreationReflection.GetNarrativeMenuOptions(manager);
            var picks = CharacterCreationReflection.GetNarrativeSelections(manager);
            CharacterRulesCapture.RecordVisit(menuId, offered);
            foreach (var pick in picks)
            {
                CharacterRulesCapture.RecordSelection(pick.Key, pick.Value);
            }

            var step = FindStep(config, menuId);
            object pickOption = null;
            string pickId = null;
            if (step != null && !string.IsNullOrWhiteSpace(step.OptionId))
            {
                // Leave a short dwell so the player sees the menu before the pick lands.
                if (_pickDwell <= 0f)
                {
                    _pickDwell = 1f;
                }
                else
                {
                    _pickDwell -= 0.5f;
                }

                if (_pickDwell <= 0f)
                {
                    foreach (var option in offered)
                    {
                        if (option == null)
                        {
                            continue;
                        }

                        if (string.Equals(
                                CharacterCreationReflection.DescribeOptionId(option),
                                step.OptionId,
                                StringComparison.OrdinalIgnoreCase))
                        {
                            pickOption = option;
                            pickId = step.OptionId;
                            break;
                        }
                    }

                    if (pickOption == null)
                    {
                        _failure = $"route option {step.OptionId} is not offered at {menuId}; offered=[{DescribeOffered(offered)}]";
                        LogOnce(_failure, $"[TBG ATTACH] {_failure}");
                    }
                }
            }

            WriteLiveIfChanged(menuId, offered, picks, pickId, step?.OptionId, config.Route);

            if (pickOption != null)
            {
                if (CharacterCreationReflection.TrySelectNarrativeOption(manager, pickOption, menuId))
                {
                    CharacterRulesCapture.RecordSelection(menuId, pickId);
                    CharacterCreationReflection.TryAdvanceSelectedNarrativeMenu(manager);
                    _pickDwell = 0f;
                    _failure = null;
                    _lastSignature = null;
                    GuildLog.Info($"[TBG ATTACH] picked {pickId} at {menuId}.", showInGame: false);
                }
                else
                {
                    _failure = $"select failed menu={menuId} option={pickId}";
                    LogOnce(_failure, $"[TBG ATTACH] {_failure}");
                }
            }

            if (pickOption == null)
            {
                AdvanceCreation(config, activeState, manager);
            }
        }

        /// <summary>Culture, the end of the narrative stage, and the plain Next stages after the route is complete.</summary>
        private static void AdvanceCreation(CharacterBuildVariantConfig config, object activeState, object manager)
        {
            if (activeState == null)
            {
                return;
            }

            var stage = CharacterCreationReflection.GetCurrentStageName(activeState);
            if (string.Equals(stage, "CharacterCreationCultureStage", StringComparison.Ordinal))
            {
                if (!WaitForStageDwell(stage))
                {
                    return;
                }

                _stageDwellKey = null;
                var skipped = CharacterCreationReflection.TrySkipCultureStage(activeState);
                LogOnce("culture:" + skipped, $"[TBG ATTACH] culture stage skip={skipped} at {stage}.");
                return;
            }

            if (string.Equals(stage, "CharacterCreationNarrativeStage", StringComparison.Ordinal)
                || string.Equals(stage, "CharacterCreationGenericStage", StringComparison.Ordinal))
            {
                if (manager == null || !IsRouteComplete(config, manager) || !WaitForStageDwell(stage))
                {
                    return;
                }

                _stageDwellKey = null;
                var advanced = CharacterCreationReflection.TryAdvanceNarrativeMenu(activeState);
                LogOnce("narrative-end:" + advanced, $"[TBG ATTACH] narrative route complete; advance to next stage={advanced}.");
                return;
            }

            if (stage == "CharacterCreationFaceGeneratorStage"
                || stage == "CharacterCreationReviewStage"
                || stage == "CharacterCreationOptionsStage"
                || stage == "CharacterCreationBannerEditorStage"
                || stage == "CharacterCreationClanNamingStage")
            {
                if (!WaitForStageDwell(stage))
                {
                    return;
                }

                _stageDwellKey = null;
                if (string.Equals(stage, "CharacterCreationReviewStage", StringComparison.Ordinal))
                {
                    HeroNamingService.ApplyDuringCharacterCreation(activeState);
                }

                var next = CharacterCreationReflection.TryNextStage(activeState);
                LogOnce("stage:" + stage + ":" + next, $"[TBG ATTACH] advanced stage {stage} next={next}.");
            }
        }

        private static bool WaitForStageDwell(string key)
        {
            if (!string.Equals(_stageDwellKey, key, StringComparison.Ordinal))
            {
                _stageDwellKey = key;
                _stageDwell = 0f;
            }

            _stageDwell += 0.5f;
            return _stageDwell >= 1f;
        }

        private static bool IsRouteComplete(CharacterBuildVariantConfig config, object manager)
        {
            if (config == null || config.Route == null || config.Route.Count == 0)
            {
                return false;
            }

            var selected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var pick in CharacterCreationReflection.GetNarrativeSelections(manager))
            {
                if (!string.IsNullOrWhiteSpace(pick.Key))
                {
                    selected.Add(pick.Key);
                }
            }

            foreach (var step in config.Route)
            {
                if (step == null || string.IsNullOrWhiteSpace(step.MenuId))
                {
                    continue;
                }

                if (!selected.Contains(step.MenuId))
                {
                    return false;
                }
            }

            return true;
        }

        /// <summary>Saves the finished character on the map under the configured name, once the map is ready.</summary>
        private static void TrySaveNamedGame(CharacterBuildVariantConfig config)
        {
            if (_saveWritten || _saveFailed || string.IsNullOrWhiteSpace(config.TestSaveName))
            {
                return;
            }

            try
            {
                if (Campaign.Current.SaveHandler.IsSaving)
                {
                    return;
                }

                var aiSaveName = DevSaveResolver.EnsureAiAuthoredSaveName(config.TestSaveName);
                if (_saveRequested)
                {
                    _saveWritten = true;
                    WriteSavedMarker(aiSaveName);
                    GuildLog.Info($"[TBG ATTACH] saved the new character as '{aiSaveName}'.", showInGame: false);
                    return;
                }

                if (!GameSessionState.IsCampaignMapReady || !GameSessionState.IsMainHeroReady)
                {
                    _mapReadySeconds = 0f;
                    return;
                }

                // Let the map and hero settle before the save starts.
                _mapReadySeconds += 0.5f;
                if (_mapReadySeconds < 2f)
                {
                    return;
                }

                _saveName = aiSaveName;
                _saveRequested = true;
                Campaign.Current.SaveHandler.SaveAs(_saveName);
                GuildLog.Info($"[TBG ATTACH] save requested as '{_saveName}'.", showInGame: false);
            }
            catch (Exception ex)
            {
                _saveFailed = true;
                GuildLog.Info($"[TBG ATTACH] save failed: {ex.Message}", showInGame: false);
            }
        }

        private static void WriteSavedMarker(string saveName)
        {
            try
            {
                var root = new Dictionary<string, object>
                {
                    ["schema"] = "tbg.character-attach-saved.v1",
                    ["writtenUtc"] = DateTime.UtcNow.ToString("o"),
                    ["gameVersion"] = ApplicationVersion.FromParametersFile().ToString(),
                    ["moduleVersionId"] = typeof(CharacterCreationAttachService).Assembly.ManifestModule.ModuleVersionId.ToString(),
                    ["saveName"] = saveName
                };
                var sb = new StringBuilder();
                CharacterRulesCapture.AppendJson(sb, root);
                var temporary = SavedPath + ".tmp";
                File.WriteAllText(temporary, sb.ToString(), Utf8);
                if (File.Exists(SavedPath))
                {
                    File.Delete(SavedPath);
                }

                File.Move(temporary, SavedPath);
            }
            catch (Exception ex)
            {
                LogOnce("saved:" + ex.Message, $"[TBG ATTACH] could not write {SavedFileName}: {ex.Message}");
            }
        }

        private static CharacterBuildRouteStep FindStep(CharacterBuildVariantConfig config, string menuId)
        {
            if (config == null || string.IsNullOrWhiteSpace(menuId))
            {
                return null;
            }

            foreach (var step in config.Route)
            {
                if (step != null
                    && string.Equals(step.MenuId, menuId, StringComparison.OrdinalIgnoreCase))
                {
                    return step;
                }
            }

            return null;
        }

        private static string DescribeOffered(List<object> offered)
        {
            var ids = new List<string>();
            foreach (var option in offered)
            {
                if (option != null)
                {
                    ids.Add(CharacterCreationReflection.DescribeOptionId(option));
                }
            }

            return string.Join(",", ids);
        }

        private static void WriteLiveIfChanged(
            string menuId,
            List<object> offered,
            List<KeyValuePair<string, string>> picks,
            string firstPickNow,
            string routeStepNow,
            List<CharacterBuildRouteStep> route)
        {
            var offeredList = new List<object>();
            foreach (var option in offered)
            {
                if (option == null)
                {
                    continue;
                }

                offeredList.Add(new Dictionary<string, object>
                {
                    ["id"] = CharacterCreationReflection.DescribeOptionId(option),
                    ["text"] = AseraiTradeSmithDecisionMap.ExtractOptionText(option)
                });
            }

            var pickedList = new List<object>();
            foreach (var pick in picks)
            {
                pickedList.Add(new Dictionary<string, object>
                {
                    ["menuId"] = pick.Key,
                    ["optionId"] = pick.Value
                });
            }

            var signature = new StringBuilder();
            signature.Append(menuId).Append('|').Append(firstPickNow).Append('|').Append(routeStepNow).Append('|').Append(_failure);
            foreach (var pick in picks)
            {
                signature.Append('|').Append(pick.Key).Append('=').Append(pick.Value);
            }

            var signatureText = signature.ToString();
            if (signatureText == _lastSignature)
            {
                return;
            }

            _lastSignature = signatureText;
            var root = new Dictionary<string, object>
            {
                ["schema"] = "tbg.character-attach.v1",
                ["writtenUtc"] = DateTime.UtcNow.ToString("o"),
                ["gameVersion"] = ApplicationVersion.FromParametersFile().ToString(),
                ["moduleVersionId"] = typeof(CharacterCreationAttachService).Assembly.ManifestModule.ModuleVersionId.ToString(),
                ["menuId"] = menuId,
                ["offered"] = offeredList,
                ["picked"] = pickedList,
                ["routeStep"] = routeStepNow,
                ["routeStepCount"] = route == null ? 0 : route.Count,
                ["failure"] = _failure
            };

            try
            {
                var sb = new StringBuilder();
                CharacterRulesCapture.AppendJson(sb, root);
                var temporary = LivePath + ".tmp";
                File.WriteAllText(temporary, sb.ToString(), Utf8);
                if (File.Exists(LivePath))
                {
                    File.Delete(LivePath);
                }

                File.Move(temporary, LivePath);
            }
            catch (Exception ex)
            {
                LogOnce("write:" + ex.Message, $"[TBG ATTACH] could not write {LiveFileName}: {ex.Message}");
            }
        }

        private static void LogOnce(string key, string message)
        {
            if (LoggedOnce.Add(key))
            {
                GuildLog.Info(message, showInGame: false);
            }
        }
    }
}
