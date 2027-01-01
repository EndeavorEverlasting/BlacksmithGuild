using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.CharacterDevelopment;
using TaleWorlds.CampaignSystem.Extensions;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.Trainer
{
    public static class TrainerModelService
    {
        public const string ConfigFileName = "BlacksmithGuild_Trainer.json";
        public const string ApplyCommand = "ApplyTrainerLevers";
        public const string ShowCommand = "ShowTrainerLevers";

        private static TrainerConfig _config = new TrainerConfig();
        private static bool _initialized;
        private static Campaign _campaign;
        private static bool _modelsRegistered;
        private static readonly List<string> _receiptLines = new List<string>();

        public static string ConfigPath => Path.Combine(BasePath.Name, ConfigFileName);
        public static bool ModelsInstalled => _modelsRegistered;
        public static string LastError { get; private set; }
        public static TrainerConfig Current => _config;

        public static void RegisterModels(CampaignGameStarter campaignStarter)
        {
            if (campaignStarter == null)
            {
                return;
            }

            try
            {
                campaignStarter.AddModel(new TrainerCharacterDevelopmentModel());
                campaignStarter.AddModel(new TrainerFoodConsumptionModel());
                campaignStarter.AddModel(new TrainerPartySizeLimitModel());
                campaignStarter.AddModel(new TrainerInventoryCapacityModel());
                campaignStarter.AddModel(new TrainerPregnancyModel());
                PregnancyMultiBirthPatch.TryApply();
                _modelsRegistered = true;
                _initialized = false;
                DebugLogger.Test("[TBG TRAINER] Registered trainer campaign models.", showInGame: false);
            }
            catch (Exception ex)
            {
                LastError = ex.Message;
                DebugLogger.Test($"[TBG TRAINER] model registration failed: {ex.Message}", showInGame: false);
            }
        }

        public static void EnsureApplied(bool forceReload)
        {
            try
            {
                var campaign = Campaign.Current;
                if (campaign == null)
                {
                    return;
                }

                if (forceReload || !_initialized || !ReferenceEquals(campaign, _campaign))
                {
                    _campaign = campaign;
                    _config = TrainerConfig.Load(ConfigPath);
                    _initialized = true;
                    DebugLogger.Test(
                        $"[TBG TRAINER] config loaded: found={_config.FoundFile}, enabled={_config.Enabled}, " +
                        $"maxSkill={_config.MaxSkillLevel}, food={_config.FoodConsumptionMultiplier}, pregnancyChance={_config.PregnancyChanceMultiplier}, multipleBirth={_config.MultipleBirthCount}, partyBonus={_config.PartySizeBonus}.",
                        showInGame: false);
                }

                LastError = null;
            }
            catch (Exception ex)
            {
                LastError = ex.Message;
                DebugLogger.Test($"[TBG TRAINER] model apply failed: {ex.Message}", showInGame: false);
            }
        }

        public static DevCommandResult ApplyTrainerLevers()
        {
            DebugLogger.Test($"Command: {ApplyCommand}");
            _receiptLines.Clear();
            EnsureApplied(forceReload: true);
            if (!File.Exists(ConfigPath))
            {
                DebugLogger.Test($"FAIL - trainer config not found: {ConfigPath}");
                ForgeStatus.SetTest(ApplyCommand, "FAIL", "Trainer config not found");
                EmitReceipt(passed: false, extraLine: "Trainer config not found");
                return DevCommandResult.Failed;
            }

            if (!string.IsNullOrEmpty(_config.LoadError))
            {
                DebugLogger.Test($"FAIL - trainer config unreadable: {_config.LoadError}");
                ForgeStatus.SetTest(ApplyCommand, "FAIL", "Trainer config unreadable");
                EmitReceipt(passed: false, extraLine: $"Trainer config unreadable: {_config.LoadError}");
                return DevCommandResult.Failed;
            }

            if (!_config.Enabled)
            {
                DebugLogger.Test("Trainer levers disabled; trainer models now return vanilla behavior.");
                ForgeStatus.SetTest(ApplyCommand, "PASS", "disabled");
                EmitReceipt(passed: true, extraLine: "Trainer levers disabled; models return vanilla behavior");
                return DevCommandResult.Success;
            }

            if (!_modelsRegistered)
            {
                DebugLogger.Test("WARN - trainer models were not registered at campaign start; short learning-rate/food/party/inventory model levers will not apply on this campaign.");
            }

            var hero = Hero.MainHero;
            if (hero?.HeroDeveloper == null)
            {
                DebugLogger.Test("FAIL - HeroDeveloper unavailable.");
                ForgeStatus.SetTest(ApplyCommand, "FAIL", "HeroDeveloper unavailable");
                EmitReceipt(passed: false, extraLine: "HeroDeveloper unavailable");
                return DevCommandResult.Failed;
            }

            var failures = 0;
            ApplyGold(hero, ref failures);
            ApplyClanTier(ref failures);
            if (!string.IsNullOrWhiteSpace(_config.PregnancyTargetName))
            {
                _receiptLines.Add($"Pregnancy target: {_config.PregnancyTargetName}");
            }

            var targets = HeroProgressionDevTools.GetProgressionTargets(_config.IncludeCompanions);
            foreach (var targetHero in targets)
            {
                var isMainHero = targetHero == hero;
                var heroLabel = isMainHero ? "main hero" : SafeHeroLabel(targetHero);
                var linePrefix = isMainHero ? string.Empty : $"[{heroLabel}] ";
                ApplyPoints(targetHero, heroLabel, linePrefix, ref failures);
                ApplyAttributeTargets(targetHero, heroLabel, linePrefix, ref failures);
                ApplySkillTargets(targetHero, heroLabel, linePrefix, ref failures);
                ApplyPerks(targetHero, heroLabel, linePrefix, ref failures);
            }

            ApplyImmediateBirth(ref failures);

            if (failures > 0)
            {
                DebugLogger.Test($"FAIL - trainer levers applied with {failures} failure(s).");
                ForgeStatus.SetTest(ApplyCommand, "FAIL", $"{failures} lever(s) failed");
                _receiptLines.Add($"{failures} lever(s) failed; see BlacksmithGuild_Phase1.log");
                EmitReceipt(passed: false);
                return DevCommandResult.Failed;
            }

            DebugLogger.Test(
                $"PASS - trainer levers applied: maxAttribute={_config.MaxAttribute}, maxFocus={_config.MaxFocusPerSkill}, " +
                $"maxSkill={_config.MaxSkillLevel}, learningRate={_config.LearningRateMultiplier}, " +
                $"foodConsumption={_config.FoodConsumptionMultiplier}, partySizeBonus={_config.PartySizeBonus}, " +
                $"inventoryBonus={_config.InventoryCapacityBonus}, pregnancyChance={_config.PregnancyChanceMultiplier}, " +
                $"multipleBirth={_config.MultipleBirthCount}, pregnancyTarget={_config.PregnancyTargetName}, deliverBirthNow={_config.DeliverBirthNow}, autoBirth={_config.AutoBirth}, " +
                $"renownTarget={_config.RenownTarget}, clanTier={_config.ClanTier}, " +
                $"includeCompanions={_config.IncludeCompanions}, targets={targets.Count}.");
            if (_modelsRegistered)
            {
                _receiptLines.Add($"Models: maxAttribute={_config.MaxAttribute}, maxFocus={_config.MaxFocusPerSkill}, maxSkill={_config.MaxSkillLevel}, learning={_config.LearningRateMultiplier}, food={_config.FoodConsumptionMultiplier}, party=+{_config.PartySizeBonus}, inventory=+{_config.InventoryCapacityBonus}");
                if (Math.Abs(_config.PregnancyChanceMultiplier - 1f) >= 0.0001f || _config.MultipleBirthCount > 0 || !string.IsNullOrWhiteSpace(_config.PregnancyTargetName))
                {
                    var birthSummary = _config.MultipleBirthCount > 0 ? _config.MultipleBirthCount.ToString() : "vanilla";
                    var targetSummary = string.IsNullOrWhiteSpace(_config.PregnancyTargetName) ? string.Empty : $", target={_config.PregnancyTargetName}";
                    _receiptLines.Add($"Pregnancy: chance x{_config.PregnancyChanceMultiplier}, children per birth={birthSummary}{targetSummary}");
                }
            }
            if (targets.Count > 1)
            {
                _receiptLines.Add($"Heroes updated: {targets.Count} (main hero + companions)");
            }
            EmitReceipt(passed: true);
            ForgeStatus.SetTest(ApplyCommand, "PASS");
            return DevCommandResult.Success;
        }

        private static void EmitReceipt(bool passed, string extraLine = null)
        {
            if (!string.IsNullOrEmpty(extraLine))
            {
                _receiptLines.Add(extraLine);
            }

            NativeConsoleReceipt.EmitCert("TRAINER LEVERS", ApplyCommand, _receiptLines, passed);
        }

        public static void DisarmAutoBirth()
        {
            try
            {
                _config?.DisableAutoBirth();
                if (File.Exists(ConfigPath))
                {
                    var raw = File.ReadAllText(ConfigPath);
                    var updated = Regex.Replace(raw, "(\"autoBirth\"\\s*:\\s*)true", "${1}false", RegexOptions.IgnoreCase);
                    if (!string.Equals(raw, updated, StringComparison.Ordinal))
                    {
                        File.WriteAllText(ConfigPath, updated);
                    }
                }

                DebugLogger.Test("[TBG TRAINER] AutoBirth disarmed after daily delivery.", showInGame: false);
            }
            catch (Exception ex)
            {
                DebugLogger.Test($"[TBG TRAINER] AutoBirth disarm failed: {ex.Message}", showInGame: false);
            }
        }

        private static void ApplyImmediateBirth(ref int failures)
        {
            if (!_config.DeliverBirthNow)
            {
                if (_config.AutoBirth)
                {
                    var count = _config.MultipleBirthCount > 0 ? _config.MultipleBirthCount : 1;
                    var target = string.IsNullOrWhiteSpace(_config.PregnancyTargetName) ? string.Empty : $" for {_config.PregnancyTargetName}";
                    _receiptLines.Add($"AutoBirth armed{target}: next daily tick delivers once ({count} child(ren)) then disarms");
                }

                return;
            }

            try
            {
                if (PregnancyMultiBirthPatch.TryDeliverNow(out var detail))
                {
                    DebugLogger.Test($"Trainer immediate birth: {detail} (requested={_config.MultipleBirthCount}).");
                    _receiptLines.Add($"Immediate birth: {detail}");
                }
                else
                {
                    failures++;
                    DebugLogger.Test($"FAIL - trainer immediate birth: {detail}");
                    _receiptLines.Add($"Immediate birth failed: {detail}");
                }
            }
            catch (Exception ex)
            {
                failures++;
                DebugLogger.Test($"FAIL - trainer immediate birth failed: {ex.Message}");
            }
        }

        private static void ApplyClanTier(ref int failures)
        {
            if (_config.ClanTier < 0 && _config.RenownTarget < 0)
            {
                return;
            }

            try
            {
                if (ClanTierTrainerService.TryApplyConfigured(_config, out var detail))
                {
                    if (!string.IsNullOrEmpty(detail))
                    {
                        _receiptLines.Add(detail);
                    }
                }
                else
                {
                    failures++;
                    DebugLogger.Test($"FAIL - {detail}");
                }
            }
            catch (Exception ex)
            {
                failures++;
                DebugLogger.Test($"FAIL - trainer clan tier lever failed: {ex.Message}");
            }
        }

        private static void ApplyGold(Hero hero, ref int failures)
        {
            if (_config.Gold <= 0)
            {
                return;
            }

            try
            {
                var before = hero.Gold;
                var delta = Math.Min(_config.Gold, Math.Max(0, 100000000 - before));
                if (delta > 0)
                {
                    GiveGoldAction.ApplyBetweenCharacters(null, hero, delta, disableNotification: true);
                }

                var after = hero.Gold;
                DebugLogger.Test($"Trainer gold: before={before}, added={delta}, after={after} (requested={_config.Gold}).");
                _receiptLines.Add($"Gold: {before} -> {after} (added {delta}, requested {_config.Gold})");
                if (delta > 0 && after < before)
                {
                    failures++;
                }
            }
            catch (Exception ex)
            {
                failures++;
                DebugLogger.Test($"FAIL - trainer gold grant failed: {ex.Message}");
            }
        }

        private static void ApplyPoints(Hero hero, string heroLabel, string linePrefix, ref int failures)
        {
            if (hero?.HeroDeveloper == null)
            {
                failures++;
                DebugLogger.Test($"FAIL - trainer points skipped: HeroDeveloper unavailable for {heroLabel}.");
                return;
            }

            if (_config.AddAttributePoints > 0)
            {
                var before = hero.HeroDeveloper.UnspentAttributePoints;
                if (HeroProgressionDevTools.AddUnspentAttributePoints(hero, _config.AddAttributePoints))
                {
                    DebugLogger.Test($"Trainer attribute points ({heroLabel}): {before} -> {hero.HeroDeveloper.UnspentAttributePoints} (+{_config.AddAttributePoints}).");
                    _receiptLines.Add($"{linePrefix}Attribute points: {before} -> {hero.HeroDeveloper.UnspentAttributePoints} (+{_config.AddAttributePoints})");
                }
                else
                {
                    failures++;
                    DebugLogger.Test($"FAIL - trainer attribute point grant failed for {heroLabel}.");
                }
            }

            if (_config.AddFocusPoints > 0)
            {
                var before = hero.HeroDeveloper.UnspentFocusPoints;
                if (HeroProgressionDevTools.AddUnspentFocusPoints(hero, _config.AddFocusPoints))
                {
                    DebugLogger.Test($"Trainer focus points ({heroLabel}): {before} -> {hero.HeroDeveloper.UnspentFocusPoints} (+{_config.AddFocusPoints}).");
                    _receiptLines.Add($"{linePrefix}Focus points: {before} -> {hero.HeroDeveloper.UnspentFocusPoints} (+{_config.AddFocusPoints})");
                }
                else
                {
                    failures++;
                    DebugLogger.Test($"FAIL - trainer focus point grant failed for {heroLabel}.");
                }
            }
        }

        private static void ApplyAttributeTargets(Hero hero, string heroLabel, string linePrefix, ref int failures)
        {
            foreach (var target in _config.AttributeTargets)
            {
                var attribute = FindAttribute(target.Key);
                if (attribute == null)
                {
                    failures++;
                    DebugLogger.Test($"FAIL - unknown attribute target: {target.Key}");
                    continue;
                }

                var before = hero.GetAttributeValue(attribute);
                if (HeroProgressionDevTools.EnsureAttribute(hero, attribute, target.Value))
                {
                    DebugLogger.Test($"Trainer attribute {attribute.StringId} ({heroLabel}): {before} -> {hero.GetAttributeValue(attribute)} (target {target.Value}).");
                    _receiptLines.Add($"{linePrefix}Attribute {attribute.StringId}: {before} -> {hero.GetAttributeValue(attribute)} (target {target.Value})");
                }
                else
                {
                    failures++;
                    DebugLogger.Test($"FAIL - could not set attribute {attribute.StringId} to {target.Value} for {heroLabel}.");
                }
            }
        }

        private static void ApplySkillTargets(Hero hero, string heroLabel, string linePrefix, ref int failures)
        {
            foreach (var target in _config.SkillTargets)
            {
                var skill = FindSkill(target.Key);
                if (skill == null)
                {
                    failures++;
                    DebugLogger.Test($"FAIL - unknown skill target: {target.Key}");
                    continue;
                }

                try
                {
                    var before = hero.GetSkillValue(skill);
                    var level = Math.Min(HeroProgressionDevTools.MaxSkillLevel, Math.Max(HeroProgressionDevTools.MinSkillLevel, target.Value));
                    var setOk = HeroProgressionDevTools.SetSkillLevel(hero, skill, level);
                    var after = hero.GetSkillValue(skill);
                    DebugLogger.Test($"Trainer skill {skill.StringId} ({heroLabel}): {before} -> {after} (target {level}).");
                    _receiptLines.Add($"{linePrefix}Skill {skill.StringId}: {before} -> {after} (target {level})");
                    if (!setOk || after != level)
                    {
                        failures++;
                    }

                    var selectedProfile = AutoCharacterBuildProfileRegistry.GetSelectedProfile();
                    if (!HeroProgressionDevTools.EnsurePreferredPerks(hero, skill, after, selectedProfile?.Id))
                    {
                        DebugLogger.Test($"Trainer perk preferences for {skill.StringId} up to {after} ({heroLabel}): conflict or unavailable preferred perk; no alternative was forced.");
                    }
                }
                catch (Exception ex)
                {
                    failures++;
                    DebugLogger.Test($"FAIL - could not set skill {skill.StringId} to {target.Value} for {heroLabel}: {ex.Message}");
                }
            }
        }

        private static void ApplyPerks(Hero hero, string heroLabel, string linePrefix, ref int failures)
        {
            if (!_config.UnlockAllPerks)
            {
                return;
            }

            try
            {
                if (hero?.HeroDeveloper == null)
                {
                    failures++;
                    DebugLogger.Test($"FAIL - trainer perks skipped: HeroDeveloper unavailable for {heroLabel}.");
                    return;
                }

                var unlocked = 0;
                foreach (var perk in PerkObject.All)
                {
                    if (perk == null || perk.IsTrash || hero.GetPerkValue(perk))
                    {
                        continue;
                    }

                    hero.HeroDeveloper.AddPerk(perk);
                    unlocked++;
                }

                DebugLogger.Test($"Trainer perks ({heroLabel}): set all perks=true, newly unlocked={unlocked}.");
                _receiptLines.Add($"{linePrefix}Perks unlocked: {unlocked}");
            }
            catch (Exception ex)
            {
                failures++;
                DebugLogger.Test($"FAIL - could not unlock all perks for {heroLabel}: {ex.Message}");
            }
        }

        private static string SafeHeroLabel(Hero hero)
        {
            try
            {
                var name = hero?.Name?.ToString();
                return string.IsNullOrWhiteSpace(name) ? "companion" : name;
            }
            catch
            {
                return "companion";
            }
        }

        public static DevCommandResult ShowTrainerLevers()
        {
            DebugLogger.Test($"Command: {ShowCommand}");
            EnsureApplied(forceReload: true);
            if (!_config.FoundFile)
            {
                DebugLogger.Test($"Trainer config not found: {ConfigPath}; trainer models return vanilla behavior.");
            }
            else
            {
                DebugLogger.Test(
                    $"Trainer config enabled={_config.Enabled}, modelsRegistered={_modelsRegistered}, maxAttribute={_config.MaxAttribute}, " +
                    $"maxFocusPerSkill={_config.MaxFocusPerSkill}, maxSkillLevel={_config.MaxSkillLevel}, " +
                    $"learningRateMultiplier={_config.LearningRateMultiplier}, foodConsumptionMultiplier={_config.FoodConsumptionMultiplier}, " +
                    $"pregnancyChanceMultiplier={_config.PregnancyChanceMultiplier}, multipleBirthCount={_config.MultipleBirthCount}, pregnancyTargetName={_config.PregnancyTargetName}, " +
                    $"partySizeBonus={_config.PartySizeBonus}, inventoryCapacityBonus={_config.InventoryCapacityBonus}, " +
                    $"unlockAllPerks={_config.UnlockAllPerks}, gold={_config.Gold}, " +
                    $"addAttributePoints={_config.AddAttributePoints}, addFocusPoints={_config.AddFocusPoints}, " +
                    $"renownTarget={_config.RenownTarget}, clanTier={_config.ClanTier}, " +
                    $"includeCompanions={_config.IncludeCompanions}, " +
                    $"skillTargets={_config.SkillTargets.Count}, attributeTargets={_config.AttributeTargets.Count}.");
            }

            if (!string.IsNullOrEmpty(LastError))
            {
                DebugLogger.Test($"Trainer last error: {LastError}");
            }

            ForgeStatus.SetTest(ShowCommand, "PASS");
            return DevCommandResult.Success;
        }

        private static CharacterAttribute FindAttribute(string name)
        {
            if (string.IsNullOrWhiteSpace(name))
            {
                return null;
            }

            switch (Normalize(name))
            {
                case "vigor":
                    return DefaultCharacterAttributes.Vigor;
                case "control":
                    return DefaultCharacterAttributes.Control;
                case "endurance":
                    return DefaultCharacterAttributes.Endurance;
                case "cunning":
                    return DefaultCharacterAttributes.Cunning;
                case "social":
                    return DefaultCharacterAttributes.Social;
                case "intelligence":
                    return DefaultCharacterAttributes.Intelligence;
                default:
                    return null;
            }
        }

        private static SkillObject FindSkill(string name)
        {
            if (string.IsNullOrWhiteSpace(name) || Skills.All == null)
            {
                return null;
            }

            var normalized = Normalize(name);
            foreach (var skill in Skills.All)
            {
                if (skill == null)
                {
                    continue;
                }

                if (string.Equals(skill.StringId, name, StringComparison.OrdinalIgnoreCase)
                    || Normalize(skill.StringId) == normalized
                    || Normalize(skill.Name?.ToString()) == normalized)
                {
                    return skill;
                }
            }

            return null;
        }

        private static string Normalize(string value)
        {
            return string.IsNullOrWhiteSpace(value)
                ? string.Empty
                : value.Replace(" ", string.Empty).Replace("_", string.Empty).Replace("-", string.Empty).ToLowerInvariant();
        }
    }
}
