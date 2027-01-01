using System;
using System.Collections;
using System.Collections.Generic;
using System.Reflection;
using BlacksmithGuild.DevTools;
using HarmonyLib;
using Helpers;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Actions;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.Localization;

namespace BlacksmithGuild.Trainer
{
    /// <summary>
    /// The native pregnancy model exposes only a twins probability, and
    /// PregnancyCampaignBehavior.CheckOffspringToDeliver hard-codes 1 or 2 children.
    /// When the trainer multipleBirthCount lever is active, this prefix replaces the
    /// delivery loop with an exact child count and still raises OnGivenBirth once with
    /// the full list, so native log entries and notifications work for every child.
    /// TryDeliverNow delivers a current pregnancy at once (no due-date wait).
    /// </summary>
    internal static class PregnancyMultiBirthPatch
    {
        private const string HarmonyId = "com.endeavoreverlasting.blacksmithguild.pregnancymultibirth";

        private static Harmony _harmony;
        private static bool _applied;
        private static bool _failureLogged;
        private static FieldInfo _heroPregnanciesField;
        private static FieldInfo _motherField;
        private static FieldInfo _fatherField;
        private static FieldInfo _dueDateField;

        public static bool IsApplied => _applied;

        public static bool TryApply()
        {
            if (_applied)
            {
                return true;
            }

            try
            {
                var behaviorType = AccessTools.TypeByName("TaleWorlds.CampaignSystem.CampaignBehaviors.PregnancyCampaignBehavior");
                var target = behaviorType == null ? null : AccessTools.Method(behaviorType, "CheckOffspringToDeliver");
                var prefix = AccessTools.Method(typeof(PregnancyMultiBirthPatch), nameof(CheckOffspringToDeliverPrefix));
                if (target == null || prefix == null)
                {
                    LogFailureOnce("PregnancyCampaignBehavior.CheckOffspringToDeliver not found");
                    return false;
                }

                _heroPregnanciesField = AccessTools.Field(behaviorType, "_heroPregnancies");
                _harmony = _harmony ?? new Harmony(HarmonyId);
                _harmony.Patch(target, prefix: new HarmonyMethod(prefix));
                _applied = true;
                GuildLog.Info(
                    "[TBG TRAINER] multiple-birth patch applied: PregnancyCampaignBehavior.CheckOffspringToDeliver prefix active.",
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                LogFailureOnce($"patch failed: {ex.Message}");
                return false;
            }
        }

        private static bool CheckOffspringToDeliverPrefix(object __instance, object pregnancy)
        {
            var config = TrainerModelService.Current;
            if (config == null || !config.Enabled || config.MultipleBirthCount <= 0 || pregnancy == null)
            {
                return true;
            }

            try
            {
                EnsurePregnancyFields(pregnancy);
                var mother = _motherField?.GetValue(pregnancy) as Hero;
                var father = _fatherField?.GetValue(pregnancy) as Hero;
                if (mother == null || father == null || _dueDateField == null)
                {
                    return true;
                }

                var dueDate = (CampaignTime)_dueDateField.GetValue(pregnancy);
                if (dueDate.IsFuture || !mother.IsAlive)
                {
                    return false;
                }

                if (!ShouldUseMultipleBirthForMother(mother, config))
                {
                    return true;
                }

                Deliver(__instance, pregnancy, mother, father, config.MultipleBirthCount, guaranteeLiveBirths: true);
                return false;
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG TRAINER] multiple-birth prefix failed; native delivery used: {ex.Message}", showInGame: false);
                return true;
            }
        }

        /// <summary>
        /// Delivers the current pregnancy of the main hero or spouse at once, bypassing the due date.
        /// Uses multipleBirthCount when set, otherwise 1 child.
        /// </summary>
        public static bool TryDeliverNow(out string detail)
        {
            return TryDeliverOrConceiveNow(allowConception: false, out detail);
        }

        /// <summary>
        /// Immediate birth for the armed auto-birth lever. If the target is not pregnant yet
        /// and has a living spouse, makes her pregnant first, then delivers at once.
        /// </summary>
        public static bool TryAutoBirthNow(out string detail)
        {
            return TryDeliverOrConceiveNow(allowConception: true, out detail);
        }

        /// <summary>
        /// Daily tick hook: one-shot autoBirth. At the next daily tick it delivers one immediate
        /// litter (conceiving first only when the target is age-eligible and has a living spouse),
        /// then disarms the lever in config and in the config file.
        /// </summary>
        public static void RunAutoBirthOnDailyTick()
        {
            var config = TrainerModelService.Current;
            if (config == null || !config.Enabled || !config.AutoBirth)
            {
                return;
            }

            try
            {
                if (TryAutoBirthNow(out var detail))
                {
                    DebugLogger.Test($"[TBG TRAINER] auto birth: {detail} (requested={config.MultipleBirthCount}); disarming autoBirth.", showInGame: false);
                    TrainerModelService.DisarmAutoBirth();
                }
                else
                {
                    DebugLogger.Test($"[TBG TRAINER] auto birth waiting: {detail}", showInGame: false);
                }
            }
            catch (Exception ex)
            {
                GuildLog.Info($"[TBG TRAINER] auto birth failed: {ex.Message}", showInGame: false);
            }
        }

        private static bool TryDeliverOrConceiveNow(bool allowConception, out string detail)
        {
            detail = null;
            try
            {
                var campaign = Campaign.Current;
                var config = TrainerModelService.Current;
                if (campaign == null)
                {
                    detail = "campaign not ready";
                    return false;
                }

                if (config == null || !config.Enabled)
                {
                    detail = "trainer disabled";
                    return false;
                }

                var behavior = campaign.GetCampaignBehavior<PregnancyCampaignBehavior>();
                if (behavior == null)
                {
                    detail = "pregnancy behavior not found";
                    return false;
                }

                if (_heroPregnanciesField == null)
                {
                    _heroPregnanciesField = AccessTools.Field(typeof(PregnancyCampaignBehavior), "_heroPregnancies");
                }

                var pregnancies = _heroPregnanciesField?.GetValue(behavior) as IList;
                var mother = SelectPregnantMother(pregnancies, config);
                if (mother == null && allowConception)
                {
                    mother = SelectConceptionMother(config);
                }

                if (mother == null)
                {
                    detail = allowConception
                        ? BuildNoConceptionDetail(config)
                        : "no pregnant spouse or clan hero found";
                    return false;
                }

                var targetedBirth = ShouldUseMultipleBirthForMother(mother, config);
                var count = targetedBirth && config.MultipleBirthCount > 0 ? config.MultipleBirthCount : 1;
                if (!mother.IsPregnant)
                {
                    if (!allowConception)
                    {
                        detail = "no pregnant spouse or clan hero found";
                        return false;
                    }

                    if (!IsHeroAgeSuitableForPregnancy(mother, campaign))
                    {
                        detail = $"target {mother.Name} is outside the pregnancy age limits (age {mother.Age:0.0})";
                        return false;
                    }

                    var fallbackFather = ResolveFather(mother, config);
                    if (fallbackFather == null)
                    {
                        detail = $"target {mother.Name} has no living spouse";
                        return false;
                    }

                    MakePregnantAction.Apply(mother);
                    pregnancies = _heroPregnanciesField?.GetValue(behavior) as IList;
                    if (!mother.IsPregnant && !string.IsNullOrWhiteSpace(config.PregnancyTargetName))
                    {
                        Deliver(behavior, null, mother, fallbackFather, count, guaranteeLiveBirths: true);
                        detail = $"delivered {count} child(ren) directly to {mother.Name} (no active pregnancy entry)";
                        return true;
                    }
                }

                object pregnancy = null;
                if (pregnancies != null)
                {
                    foreach (var entry in pregnancies)
                    {
                        if (entry == null)
                        {
                            continue;
                        }

                        EnsurePregnancyFields(entry);
                        var entryMother = _motherField?.GetValue(entry) as Hero;
                        if (ReferenceEquals(entryMother, mother))
                        {
                            pregnancy = entry;
                            break;
                        }
                    }
                }

                var father = ResolveFather(mother, config);
                if (pregnancy != null)
                {
                    var entryFather = _fatherField?.GetValue(pregnancy) as Hero;
                    if (entryFather != null && entryFather.IsAlive)
                    {
                        father = entryFather;
                    }
                }

                if (father == null)
                {
                    detail = $"pregnant hero {mother.Name} has no spouse";
                    return false;
                }

                Deliver(behavior, pregnancy, mother, father, count, guaranteeLiveBirths: targetedBirth);
                detail = $"delivered {count} child(ren) to {mother.Name}";
                return true;
            }
            catch (Exception ex)
            {
                detail = $"immediate birth failed: {ex.Message}";
                return false;
            }
        }

        private static void Deliver(object behaviorInstance, object pregnancy, Hero mother, Hero father, int requestedCount, bool guaranteeLiveBirths = false)
        {
            var model = Campaign.Current?.Models?.PregnancyModel;
            if (model == null)
            {
                throw new InvalidOperationException("PregnancyModel unavailable");
            }

            var children = new List<Hero>();
            var stillbornCount = 0;
            for (var i = 0; i < requestedCount; i++)
            {
                if (!guaranteeLiveBirths && MBRandom.RandomFloat <= model.StillbirthProbability)
                {
                    stillbornCount++;
                    var stillbornText = new TextObject("{=pw4cUPEn}{MOTHER.LINK} has delivered stillborn.");
                    StringHelpers.SetCharacterProperties("MOTHER", mother.CharacterObject, stillbornText);
                    InformationManager.DisplayMessage(new InformationMessage(stillbornText.ToString()));
                    continue;
                }

                var isFemale = MBRandom.RandomFloat <= model.DeliveringFemaleOffspringProbability;
                var child = HeroCreator.DeliverOffSpring(mother, father, isFemale);
                if (child != null)
                {
                    children.Add(child);
                }
            }

            CampaignEventDispatcher.Instance.OnGivenBirth(mother, children, stillbornCount);
            mother.IsPregnant = false;
            var pregnancies = _heroPregnanciesField?.GetValue(behaviorInstance) as IList;
            if (pregnancies != null && pregnancy != null)
            {
                pregnancies.Remove(pregnancy);
            }

            if (mother != Hero.MainHero && MBRandom.RandomFloat <= model.MaternalMortalityProbabilityInLabor)
            {
                KillCharacterAction.ApplyInLabor(mother);
            }

            DebugLogger.Test(
                $"[TBG TRAINER] multiple birth delivered: mother={mother.Name}, children={children.Count}, " +
                $"stillborn={stillbornCount}, requested={requestedCount}.",
                showInGame: false);
        }

        private static bool IsHeroAgeSuitableForPregnancy(Hero hero, Campaign campaign)
        {
            if (hero == null)
            {
                return false;
            }

            try
            {
                var model = campaign?.Models?.PregnancyModel;
                if (model != null)
                {
                    for (var type = model.GetType(); type != null; type = type.BaseType)
                    {
                        var method = type.GetMethod(
                            "IsHeroAgeSuitableForPregnancy",
                            BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
                        var parameters = method?.GetParameters();
                        if (method != null && method.ReturnType == typeof(bool)
                            && parameters != null && parameters.Length == 1
                            && parameters[0].ParameterType == typeof(Hero))
                        {
                            return (bool)method.Invoke(model, new object[] { hero });
                        }
                    }
                }
            }
            catch
            {
                // Fall back to the vanilla limits below.
            }

            return hero.Age >= 18f && hero.Age <= 45f;
        }

        private static Hero SelectConceptionMother(TrainerConfig config)
        {
            if (config != null && !string.IsNullOrWhiteSpace(config.PregnancyTargetName))
            {
                var target = ResolveTargetHero(config.PregnancyTargetName);
                if (target != null && target.IsAlive && target.IsFemale)
                {
                    return target;
                }

                return null;
            }

            var mainHero = Hero.MainHero;
            if (mainHero == null)
            {
                return null;
            }

            if (mainHero.IsAlive && mainHero.IsFemale && mainHero.Spouse != null && mainHero.Spouse.IsAlive)
            {
                return mainHero;
            }

            var spouse = mainHero.Spouse;
            if (spouse != null && spouse.IsAlive && spouse.IsFemale && spouse.Spouse != null && spouse.Spouse.IsAlive)
            {
                return spouse;
            }

            return null;
        }

        private static Hero SelectPregnantMother(IList pregnancies, TrainerConfig config)
        {
            if (config != null && !string.IsNullOrWhiteSpace(config.PregnancyTargetName))
            {
                var target = ResolveTargetHero(config.PregnancyTargetName);
                if (target != null && target.IsAlive && target.IsPregnant)
                {
                    return target;
                }
            }

            var mainHero = Hero.MainHero;
            if (mainHero == null)
            {
                return null;
            }

            if (mainHero.IsAlive && mainHero.IsFemale && mainHero.IsPregnant)
            {
                return mainHero;
            }

            var spouse = mainHero.Spouse;
            if (spouse != null && spouse.IsAlive && spouse.IsPregnant)
            {
                return spouse;
            }

            if (pregnancies != null)
            {
                foreach (var entry in pregnancies)
                {
                    if (entry == null)
                    {
                        continue;
                    }

                    EnsurePregnancyFields(entry);
                    var entryMother = _motherField?.GetValue(entry) as Hero;
                    if (entryMother != null && entryMother.IsAlive && entryMother.IsPregnant
                        && entryMother.Clan != null && ReferenceEquals(entryMother.Clan, mainHero.Clan))
                    {
                        return entryMother;
                    }
                }
            }

            return null;
        }

        private static Hero ResolveFather(Hero mother, TrainerConfig config)
        {
            if (mother == null)
            {
                return null;
            }

            if (mother.Spouse != null && mother.Spouse.IsAlive && !ReferenceEquals(mother.Spouse, mother))
            {
                return mother.Spouse;
            }

            var mainHero = Hero.MainHero;
            if (mainHero != null && mainHero.IsAlive && !ReferenceEquals(mainHero, mother) && !mainHero.IsFemale)
            {
                return mainHero;
            }

            return null;
        }

        private static bool ShouldUseMultipleBirthForMother(Hero mother, TrainerConfig config)
        {
            if (config == null || mother == null)
            {
                return false;
            }

            if (string.IsNullOrWhiteSpace(config.PregnancyTargetName))
            {
                return config.MultipleBirthCount > 0;
            }

            return HeroNameMatches(mother, config.PregnancyTargetName);
        }

        private static string BuildNoConceptionDetail(TrainerConfig config)
        {
            if (config != null && !string.IsNullOrWhiteSpace(config.PregnancyTargetName))
            {
                var target = ResolveTargetHero(config.PregnancyTargetName);
                if (target == null)
                {
                    return $"pregnancy target '{config.PregnancyTargetName}' was not found among living heroes";
                }

                if (!target.IsFemale)
                {
                    return $"pregnancy target '{target.Name}' is not female";
                }

                return $"pregnancy target '{target.Name}' is not available for conception";
            }

            return "no living spouse for the main hero, or spouse is not in the player clan";
        }

        private static Hero ResolveTargetHero(string targetName)
        {
            if (string.IsNullOrWhiteSpace(targetName))
            {
                return null;
            }

            try
            {
                var heroes = Hero.AllAliveHeroes;
                if (heroes == null)
                {
                    return null;
                }

                Hero partial = null;
                foreach (var hero in heroes)
                {
                    if (hero == null || !hero.IsAlive)
                    {
                        continue;
                    }

                    if (HeroNameMatches(hero, targetName))
                    {
                        return hero;
                    }

                    if (partial == null && hero.Name != null
                        && hero.Name.ToString().IndexOf(targetName.Trim(), StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        partial = hero;
                    }
                }

                return partial;
            }
            catch
            {
                return null;
            }
        }

        private static bool HeroNameMatches(Hero hero, string targetName)
        {
            if (hero == null || string.IsNullOrWhiteSpace(targetName))
            {
                return false;
            }

            var trimmed = targetName.Trim();
            try
            {
                if (string.Equals(hero.StringId, trimmed, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }

                var name = hero.Name?.ToString() ?? string.Empty;
                return string.Equals(name, trimmed, StringComparison.OrdinalIgnoreCase)
                    || name.IndexOf(trimmed, StringComparison.OrdinalIgnoreCase) >= 0;
            }
            catch
            {
                return false;
            }
        }

        private static void EnsurePregnancyFields(object pregnancy)
        {
            if (pregnancy == null || _motherField != null)
            {
                return;
            }

            var pregnancyType = pregnancy.GetType();
            _motherField = AccessTools.Field(pregnancyType, "Mother");
            _fatherField = AccessTools.Field(pregnancyType, "Father");
            _dueDateField = AccessTools.Field(pregnancyType, "DueDate");
        }

        private static void LogFailureOnce(string detail)
        {
            if (_failureLogged)
            {
                return;
            }

            _failureLogged = true;
            GuildLog.Info($"[TBG TRAINER] multiple-birth patch skipped: {detail}", showInGame: false);
        }
    }
}
