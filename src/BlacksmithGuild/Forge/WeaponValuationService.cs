using System;
using BlacksmithGuild.DevTools.Reporting;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;

namespace BlacksmithGuild.Forge
{
    /// <summary>
    /// Shared weapon valuation rules. The native base value (<see cref="ItemObject.Value"/>)
    /// comes from DefaultItemValueModel: damage, speed, length, weapon tier and materials feed
    /// the tier, and value grows as 2.75^tierf. A settlement never pays that base value for a
    /// weapon directly: it pays Floor(baseValue * basePriceFactor / (1 + tradePenalty)). For a
    /// non-trade weapon the sell penalty includes 1.5 + max(0, tierf - 1) * 0.25, and the town
    /// base price factor is clamped to 0.8..1.3 by category supply, demand and stock. Perks,
    /// Trade skill, war and settlement type change the result further.
    /// </summary>
    public static class WeaponValuationService
    {
        public const string Rule =
            "Weapon worth is the native ItemObject.Value from the game's item value formula (damage, speed, length, tier and materials). " +
            "Settlement sale is the native Town.GetItemPrice(item, party, isSelling: true): Floor(Value * basePriceFactor / (1 + tradePenalty)), " +
            "with non-trade sell penalty 1.5 + max(0, tierf - 1) * 0.25 and a town price factor of 0.8..1.3. " +
            "Never treat base value as the settlement offer.";

        public sealed class WeaponValuation
        {
            public int BaseValue { get; set; }
            public float Tierf { get; set; }
            public int SellPrice { get; set; }
            public string SettlementName { get; set; }
            public string SellSource { get; set; }
            public float SellRatio { get; set; }
        }

        public static int ReadNativeValue(ItemObject item)
        {
            try
            {
                return item != null ? item.Value : 0;
            }
            catch
            {
                return 0;
            }
        }

        public static float ReadTierf(ItemObject item)
        {
            try
            {
                return item != null ? item.Tierf : 0f;
            }
            catch
            {
                return 0f;
            }
        }

        public static Settlement CurrentTown()
        {
            try
            {
                var settlement = Settlement.CurrentSettlement;
                return settlement != null && settlement.IsTown ? settlement : null;
            }
            catch
            {
                return null;
            }
        }

        public static int ReadSettlementSellPrice(Settlement settlement, ItemObject item, MobileParty party = null)
        {
            try
            {
                if (settlement == null || !settlement.IsTown || settlement.Town == null || item == null)
                {
                    return 0;
                }

                return settlement.Town.GetItemPrice(item, party ?? MobileParty.MainParty, isSelling: true);
            }
            catch
            {
                return 0;
            }
        }

        /// <summary>
        /// Native quote with no town supply/demand factor or merchant modifiers. It uses the
        /// game's own TradeItemPriceFactorModel with zero town stock/supply/demand, so the
        /// party Trade skill and weapon sell penalty still apply. Use it only when the party is
        /// not in a town; in a town use the real town quote.
        /// </summary>
        public static int ReadBaselineSellPrice(ItemObject item, MobileParty party = null)
        {
            try
            {
                if (item == null || Campaign.Current?.Models?.TradeItemPriceFactorModel == null)
                {
                    return 0;
                }

                var model = Campaign.Current.Models.TradeItemPriceFactorModel;
                var price = model.GetPrice(
                    new EquipmentElement(item),
                    party ?? MobileParty.MainParty,
                    null,
                    isSelling: true,
                    inStoreValue: 0f,
                    supply: 0f,
                    demand: 0f);
                return price > 0 ? price : 0;
            }
            catch
            {
                return 0;
            }
        }

        public static WeaponValuation Describe(ItemObject item, Settlement settlement = null, MobileParty party = null)
        {
            var valuation = new WeaponValuation
            {
                BaseValue = ReadNativeValue(item),
                Tierf = ReadTierf(item)
            };
            if (item == null)
            {
                return valuation;
            }

            var town = settlement != null && settlement.IsTown ? settlement : null;
            if (town != null)
            {
                valuation.SellPrice = ReadSettlementSellPrice(town, item, party);
                valuation.SettlementName = SafeSettlementName(town);
                valuation.SellSource = "settlement";
            }
            else
            {
                valuation.SellPrice = ReadBaselineSellPrice(item, party);
                valuation.SellSource = "baseline";
            }

            if (valuation.SellPrice > 0 && valuation.BaseValue > 0)
            {
                valuation.SellRatio = valuation.SellPrice / (float)valuation.BaseValue;
            }

            return valuation;
        }

        public static string SafeSettlementName(Settlement settlement)
        {
            try
            {
                return settlement != null ? settlement.Name?.ToString() ?? settlement.StringId : null;
            }
            catch
            {
                return null;
            }
        }

        public static string DescribeForReport(ItemObject item, Settlement settlement = null, MobileParty party = null)
        {
            var valuation = Describe(item, settlement, party);
            return "base=" + valuation.BaseValue
                + ", tierf=" + valuation.Tierf.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture)
                + ", sell=" + valuation.SellPrice
                + (valuation.SettlementName != null ? " at " + valuation.SettlementName : " (" + valuation.SellSource + ")");
        }
    }
}
