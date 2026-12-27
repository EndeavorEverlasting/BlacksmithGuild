using System;
using System.Globalization;
using System.IO;
using System.Text;
using BlacksmithGuild.DevTools;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.Library;

namespace BlacksmithGuild.Treasury
{
    public static class GoldDeficitGuardService
    {
        public const string ConfigFileName = "BlacksmithGuild_GoldDeficitGuard.json";
        public const string ReportFileName = "BlacksmithGuild_TreasuryGoldGuard.json";
        public const int NoAnchor = -1;

        private static readonly string ConfigPath =
            Path.Combine(BasePath.Name, ConfigFileName);

        private static readonly string ReportPath =
            Path.Combine(BasePath.Name, ReportFileName);

        private static GoldDeficitGuardSettings _settings;
        private static bool _settingsLoaded;
        private static int _topUpCount;
        private static string _lastTopUpUtc = string.Empty;
        private static int _lastTopUpBefore;
        private static int _lastTopUpGrant;
        private static int _lastTopUpAfter;
        private static int _lastTopUpAnchor;

        public static GoldDeficitGuardSettings Settings
        {
            get
            {
                EnsureSettingsLoaded();
                return _settings;
            }
        }

        public static int TopUpCount => _topUpCount;

        public static void ResetForCampaign()
        {
            _settingsLoaded = false;
            _topUpCount = 0;
            _lastTopUpUtc = string.Empty;
            _lastTopUpBefore = 0;
            _lastTopUpGrant = 0;
            _lastTopUpAfter = 0;
            _lastTopUpAnchor = NoAnchor;
        }

        public static void Poll(ref int savedAnchor)
        {
            try
            {
                var campaign = Campaign.Current;
                if (campaign == null)
                {
                    return;
                }

                var hero = Hero.MainHero;
                if (hero == null)
                {
                    return;
                }

                var settings = Settings;
                var currentGold = hero.Gold;
                var evaluation = GoldDeficitGuardPolicy.Evaluate(
                    currentGold,
                    savedAnchor,
                    savedAnchor >= 0,
                    settings);

                if (evaluation.AnchorInitialized)
                {
                    savedAnchor = evaluation.NextAnchor;
                    DebugLogger.Test(
                        $"[TBG GOLD GUARD] Initial anchor measured at {currentGold:N0} denars " +
                        $"(target={settings.TargetGold:N0}, deficitThreshold={settings.DeficitThreshold:N0}).",
                        showInGame: false);
                    WriteReport(currentGold, savedAnchor, evaluation.DeficitFromAnchor);
                    return;
                }

                if (!settings.Enabled)
                {
                    savedAnchor = evaluation.NextAnchor;
                    return;
                }

                if (evaluation.Triggered && evaluation.GrantGold > 0)
                {
                    var before = hero.Gold;
                    try
                    {
                        GiveGoldAction.ApplyBetweenCharacters(null, hero, evaluation.GrantGold, disableNotification: true);
                    }
                    catch (Exception ex)
                    {
                        DebugLogger.Test($"[TBG GOLD GUARD] Top-up failed: {ex.Message}", showInGame: false);
                        return;
                    }

                    var after = hero.Gold;
                    if (after <= before)
                    {
                        DebugLogger.Test(
                            $"[TBG GOLD GUARD] Top-up had no effect: before={before}, requested={evaluation.GrantGold}, after={after}.",
                            showInGame: false);
                        return;
                    }

                    _topUpCount++;
                    _lastTopUpUtc = DateTime.UtcNow.ToString("o");
                    _lastTopUpBefore = before;
                    _lastTopUpGrant = after - before;
                    _lastTopUpAfter = after;
                    _lastTopUpAnchor = evaluation.NextAnchor;
                    savedAnchor = Math.Max(evaluation.NextAnchor, after);

                    DebugLogger.Test(
                        $"[TBG GOLD GUARD] Triggered: before={before}, anchor={evaluation.PreviousAnchor}, " +
                        $"deficit={evaluation.DeficitFromAnchor}, granted={after - before}, after={after}, " +
                        $"newAnchor={savedAnchor}, topUps={_topUpCount}.",
                        showInGame: false);
                    InGameNotice.Success(
                        $"Gold guard: {before:N0} -> {after:N0} denars (anchor {evaluation.PreviousAnchor:N0}).");
                    WriteReport(after, savedAnchor, 0);
                    return;
                }

                savedAnchor = evaluation.NextAnchor;
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG GOLD GUARD] Poll failed: {ex.Message}", showInGame: false);
            }
        }

        private static void EnsureSettingsLoaded()
        {
            if (_settingsLoaded)
            {
                return;
            }

            _settings = GoldDeficitGuardSettings.Load(ConfigPath);
            _settingsLoaded = true;
        }

        private static void WriteReport(int currentGold, int anchorGold, int deficitFromAnchor)
        {
            try
            {
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine($"  \"generatedUtc\": \"{Escape(DateTime.UtcNow.ToString("o"))}\",");
                builder.AppendLine($"  \"enabled\": {(_settings != null && _settings.Enabled).ToString().ToLowerInvariant()},");
                builder.AppendLine($"  \"targetGold\": {(_settings != null ? _settings.TargetGold : GoldDeficitGuardPolicy.DefaultTargetGold)},");
                builder.AppendLine($"  \"deficitThreshold\": {(_settings != null ? _settings.DeficitThreshold : GoldDeficitGuardPolicy.DefaultDeficitThreshold)},");
                builder.AppendLine($"  \"anchorGold\": {anchorGold},");
                builder.AppendLine($"  \"currentGold\": {currentGold},");
                builder.AppendLine($"  \"deficitFromAnchor\": {Math.Max(0, deficitFromAnchor)},");
                builder.AppendLine($"  \"topUpCount\": {_topUpCount},");
                builder.AppendLine($"  \"lastTopUpUtc\": \"{Escape(_lastTopUpUtc)}\",");
                builder.AppendLine($"  \"lastTopUpBefore\": {_lastTopUpBefore},");
                builder.AppendLine($"  \"lastTopUpGrant\": {_lastTopUpGrant},");
                builder.AppendLine($"  \"lastTopUpAfter\": {_lastTopUpAfter},");
                builder.AppendLine($"  \"lastTopUpAnchor\": {_lastTopUpAnchor}");
                builder.AppendLine("}");
                File.WriteAllText(ReportPath, builder.ToString());
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG GOLD GUARD] Report write failed: {ex.Message}", showInGame: false);
            }
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");
        }
    }
}
