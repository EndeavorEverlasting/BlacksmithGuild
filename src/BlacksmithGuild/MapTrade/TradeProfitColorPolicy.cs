using System;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CampaignBehaviors;
using TaleWorlds.CampaignSystem.Inventory;
using TaleWorlds.Core;

namespace BlacksmithGuild.MapTrade
{
    /// <summary>
    /// Native Bannerlord trade price color rule, replicated from the game itself:
    /// SPItemVM.GetProfitTypeFromDiff and SPItemVM.UpdateProfitType in
    /// TaleWorlds.CampaignSystem.ViewModelCollection.dll, and the average purchase price
    /// kept by TradeSkillCampaignBehavior (ItemsTradeData) behind IPlayerTradeBehavior.
    ///
    ///   averageValue = -IPlayerTradeBehavior.GetProjectedProfit(element, sellPrice) + sellPrice
    ///   currentValue = sellPrice (the price the town pays the player, Town.GetItemPrice(item, party, isSelling: true))
    ///
    ///   ProfitTypes: HighLoss=-2, Loss=-1, Default=0, Profit=1, HighProfit=2
    ///   HighProfit (the red price = grossly above average): averageValue &lt; currentValue * 0.8
    ///   Profit: averageValue &lt; currentValue * 0.95
    ///   Loss: averageValue &gt; currentValue * 1.05
    ///   HighLoss: averageValue &gt; currentValue * 1.2
    ///   Default otherwise.
    ///
    /// An item with no recorded native average purchase price has averageValue 0 and color
    /// Default (not red). The trading lifecycle never sells such an item: only a red
    /// (HighProfit) price is a sell price.
    /// </summary>
    public static class TradeProfitColorPolicy
    {
        public enum ProfitType
        {
            HighLoss = -2,
            Loss = -1,
            Default = 0,
            Profit = 1,
            HighProfit = 2
        }

        /// <summary>Native thresholds (SPItemVM.GetProfitTypeFromDiff).</summary>
        public const float HighProfitFactor = 0.8f;
        public const float ProfitFactor = 0.95f;
        public const float LossFactor = 1.05f;
        public const float HighLossFactor = 1.2f;

        public const string Rule =
            "Native price color only: never sell an item unless its price color is red. " +
            "Red is the game's HighProfit band (SPItemVM.GetProfitTypeFromDiff): " +
            "average purchase price < sell price * 0.8 (sell price grossly above average). " +
            "Items with no native average purchase price have color Default and are never sold.";

        public static ProfitType GetProfitTypeFromDiff(float averageValue, float currentValue)
        {
            if (averageValue != 0f)
            {
                if (averageValue < currentValue * HighProfitFactor)
                {
                    return ProfitType.HighProfit;
                }

                if (averageValue < currentValue * ProfitFactor)
                {
                    return ProfitType.Profit;
                }

                if (averageValue > currentValue * LossFactor)
                {
                    return ProfitType.Loss;
                }

                if (averageValue > currentValue * HighLossFactor)
                {
                    return ProfitType.HighLoss;
                }

                return ProfitType.Default;
            }

            return ProfitType.Default;
        }

        public static bool IsRedPrice(ProfitType type)
        {
            return type == ProfitType.HighProfit;
        }

        /// <summary>
        /// Reads the native average purchase price the same way SPItemVM.UpdateProfitType does:
        /// averageValue = -GetProjectedProfit(element, sellPrice) + sellPrice, where the
        /// behavior is the game's own TradeSkillCampaignBehavior (IPlayerTradeBehavior).
        /// Returns false when no positive native average price exists for the item.
        /// </summary>
        public static bool TryReadAveragePrice(ItemRosterElement element, int sellPrice, out int averagePrice)
        {
            averagePrice = 0;
            try
            {
                if (element.EquipmentElement.Item == null || Campaign.Current == null)
                {
                    return false;
                }

                var behavior = Campaign.Current.GetCampaignBehavior<TradeSkillCampaignBehavior>();
                var tradeBehavior = behavior as IPlayerTradeBehavior;
                if (tradeBehavior == null)
                {
                    return false;
                }

                var projectedProfit = tradeBehavior.GetProjectedProfit(element, sellPrice);
                averagePrice = -projectedProfit + sellPrice;
                return averagePrice > 0;
            }
            catch
            {
                averagePrice = 0;
                return false;
            }
        }

        public static ProfitType GetNativeProfitType(ItemRosterElement element, int sellPrice, out int averagePrice)
        {
            if (!TryReadAveragePrice(element, sellPrice, out averagePrice))
            {
                return ProfitType.Default;
            }

            return GetProfitTypeFromDiff(averagePrice, sellPrice);
        }

        public static bool IsRedPrice(ItemRosterElement element, int sellPrice, out ProfitType type, out int averagePrice)
        {
            type = GetNativeProfitType(element, sellPrice, out averagePrice);
            return IsRedPrice(type);
        }
    }
}
