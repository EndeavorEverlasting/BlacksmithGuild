using System;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.GameComponents;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;
using TaleWorlds.Localization;

namespace BlacksmithGuild.Trainer
{
    public sealed class TrainerCharacterDevelopmentModel : DefaultCharacterDevelopmentModel
    {
        private static readonly TextObject TrainerLearningLimitText = new TextObject("{=!}TBG Trainer learning limit");

        private static TrainerConfig Current => TrainerModelService.Current;

        public override int MaxAttribute => Current.Enabled ? Current.MaxAttribute : 10;

        public override int MaxFocusPerSkill => Current.Enabled ? Current.MaxFocusPerSkill : 5;

        public override ExplainedNumber CalculateLearningLimit(
            IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes,
            int focusValue,
            SkillObject skill,
            bool includeDescriptions = false)
        {
            var result = base.CalculateLearningLimit(characterAttributes, focusValue, skill, includeDescriptions);
            var config = Current;
            if (config.Enabled && config.MaxSkillLevel > result.ResultNumber)
            {
                result.Add(config.MaxSkillLevel - result.ResultNumber, TrainerLearningLimitText);
            }

            return result;
        }

        public override ExplainedNumber CalculateLearningRate(
            IReadOnlyPropertyOwner<CharacterAttribute> characterAttributes,
            int focusValue,
            int skillValue,
            SkillObject skill,
            bool includeDescriptions = false)
        {
            var result = base.CalculateLearningRate(characterAttributes, focusValue, skillValue, skill, includeDescriptions);
            var config = Current;
            if (!config.Enabled || Math.Abs(config.LearningRateMultiplier - 1f) < 0.0001f)
            {
                return result;
            }

            var rate = result.ResultNumber * config.LearningRateMultiplier;
            if (rate < 0f)
            {
                rate = 0f;
            }

            return new ExplainedNumber(rate, includeDescriptions);
        }
    }

    public sealed class TrainerFoodConsumptionModel : DefaultMobilePartyFoodConsumptionModel
    {
        private const float MinimumDailyConsumption = -0.01f;

        private static TrainerConfig Current => TrainerModelService.Current;

        public override ExplainedNumber CalculateDailyBaseFoodConsumptionf(MobileParty party, bool includeDescription = false)
        {
            var config = Current;
            if (config.Enabled && IsPlayerParty(party) && config.FoodConsumptionMultiplier <= 0f)
            {
                return new ExplainedNumber(MinimumDailyConsumption, includeDescription);
            }

            return base.CalculateDailyBaseFoodConsumptionf(party, includeDescription);
        }

        public override ExplainedNumber CalculateDailyFoodConsumptionf(MobileParty party, ExplainedNumber baseConsumption)
        {
            var config = Current;
            if (!config.Enabled || !IsPlayerParty(party))
            {
                return base.CalculateDailyFoodConsumptionf(party, baseConsumption);
            }

            var multiplier = config.FoodConsumptionMultiplier;
            if (multiplier <= 0f)
            {
                return new ExplainedNumber(MinimumDailyConsumption, false);
            }

            var result = base.CalculateDailyFoodConsumptionf(party, baseConsumption);
            if (Math.Abs(multiplier - 1f) < 0.0001f)
            {
                return result;
            }

            return new ExplainedNumber(Math.Min(MinimumDailyConsumption, result.ResultNumber * multiplier), false);
        }

        private static bool IsPlayerParty(MobileParty party)
        {
            if (party == null)
            {
                return false;
            }

            if (party.IsMainParty)
            {
                return true;
            }

            var leader = party.LeaderHero;
            return leader != null
                && leader.Clan != null
                && Clan.PlayerClan != null
                && ReferenceEquals(leader.Clan, Clan.PlayerClan);
        }
    }

    public sealed class TrainerPregnancyModel : DefaultPregnancyModel
    {
        private static TrainerConfig Current => TrainerModelService.Current;

        public override float GetDailyChanceOfPregnancyForHero(Hero hero)
        {
            var result = base.GetDailyChanceOfPregnancyForHero(hero);
            var config = Current;
            if (!config.Enabled || Math.Abs(config.PregnancyChanceMultiplier - 1f) < 0.0001f)
            {
                return result;
            }

            var chance = result * config.PregnancyChanceMultiplier;
            if (chance < 0f)
            {
                chance = 0f;
            }
            else if (chance > 1f)
            {
                chance = 1f;
            }

            return chance;
        }
    }

    public sealed class TrainerPartySizeLimitModel : DefaultPartySizeLimitModel
    {
        private static readonly TextObject TrainerPartySizeText = new TextObject("{=!}TBG Trainer party size bonus");

        private static TrainerConfig Current => TrainerModelService.Current;

        public override ExplainedNumber GetPartyMemberSizeLimit(
            PartyBase party,
            bool isCurrentlyAtSea,
            bool includeDescriptions = false)
        {
            var result = base.GetPartyMemberSizeLimit(party, isCurrentlyAtSea, includeDescriptions);
            var config = Current;
            if (config.Enabled
                && config.PartySizeBonus > 0
                && party != null
                && party.IsMobile
                && party.MobileParty != null
                && party.MobileParty.IsMainParty)
            {
                result.Add(config.PartySizeBonus, TrainerPartySizeText);
            }

            return result;
        }
    }

    public sealed class TrainerInventoryCapacityModel : DefaultInventoryCapacityModel
    {
        private static readonly TextObject TrainerInventoryText = new TextObject("{=!}TBG Trainer inventory capacity bonus");

        private static TrainerConfig Current => TrainerModelService.Current;

        public override ExplainedNumber CalculateInventoryCapacity(
            MobileParty mobileParty,
            bool isCurrentlyAtSea,
            bool includeDescriptions = false,
            int additionalTroops = 0,
            int additionalSpareMounts = 0,
            int additionalPackAnimals = 0,
            bool includeFollowers = false)
        {
            var result = base.CalculateInventoryCapacity(
                mobileParty,
                isCurrentlyAtSea,
                includeDescriptions,
                additionalTroops,
                additionalSpareMounts,
                additionalPackAnimals,
                includeFollowers);
            var config = Current;
            if (config.Enabled
                && config.InventoryCapacityBonus > 0
                && mobileParty != null
                && mobileParty.IsMainParty)
            {
                result.Add(config.InventoryCapacityBonus, TrainerInventoryText);
            }

            return result;
        }
    }
}
