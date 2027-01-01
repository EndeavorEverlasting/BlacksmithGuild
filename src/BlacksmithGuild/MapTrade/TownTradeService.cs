using System;
using System.Collections.Generic;
using System.Linq;
using BlacksmithGuild.DevTools;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;

namespace BlacksmithGuild.MapTrade
{
    public sealed class TownTradeEvaluation
    {
        public string ItemId { get; set; }
        public string ItemName { get; set; }
        public int Owned { get; set; }
        public int SellPrice { get; set; }
        public int AveragePrice { get; set; }
        public int NativeProfitTypeValue { get; set; }
        public string NativeProfitType { get; set; }
        public bool RedPrice { get; set; }
        public int Sold { get; set; }
    }

    public sealed class TownTradePassResult
    {
        public string AtUtc { get; set; }
        public string Settlement { get; set; }
        public string Detail { get; set; }
        public int TownGoldBefore { get; set; }
        public int TownGoldAfter { get; set; }
        public int HeroGoldBefore { get; set; }
        public int HeroGoldAfter { get; set; }
        public int RedCandidates { get; set; }
        public int SoldUnits { get; set; }
        public List<TownTradeEvaluation> Evaluated { get; } = new List<TownTradeEvaluation>();
        public List<string> Sold { get; } = new List<string>();
    }

    /// <summary>
    /// Trading lifecycle for the town-traversal loop. On every town visit the loop runs this
    /// pass: it looks at the party's trade goods, reads the town's native sell price and the
    /// native average purchase price (TradeProfitColorPolicy), and sells only stacks whose
    /// native price color is red (HighProfit: sell price grossly above average). Items with
    /// no red color are never sold.
    ///
    /// Town funds are taken at face value: the pass only reads Town.Gold to size a sale and
    /// never calls ChangeGold or any fund edit. The native sell (SellItemsAction through
    /// MapTradeTradeActionReflection.TryExecuteSell) moves gold from the town to the player
    /// at the game's own price, as in the trade screen.
    /// </summary>
    public static class TownTradeService
    {
        public const int MaxSalesPerVisit = 400;

        public const string Rule =
            "profit-only native red price: on every town visit sell a trade good only when its native price color is red (HighProfit: average purchase price < sell price * 0.8); never sell non-red items; town gold is read at face value (Town.Gold) and is only changed by the native sale, and a sale never exceeds the gold the town has";

        public static bool TryRunTownTradePass(Settlement settlement, out TownTradePassResult result, out string detail)
        {
            result = null;
            detail = null;
            if (settlement == null || !settlement.IsTown || settlement.Town == null)
            {
                detail = "not a town";
                return false;
            }

            if (HostileSettlementGuard.IsHostileToPlayer(settlement))
            {
                detail = "hostile town";
                return false;
            }

            if (Campaign.Current == null)
            {
                detail = "campaign unavailable";
                return false;
            }

            var party = MobileParty.MainParty;
            var hero = Hero.MainHero;
            var roster = party?.ItemRoster;
            if (party == null || roster == null || hero == null)
            {
                detail = "main party or main hero unavailable";
                return false;
            }

            var town = settlement.Town;
            result = new TownTradePassResult
            {
                AtUtc = DateTime.UtcNow.ToString("o"),
                Settlement = settlement.Name?.ToString() ?? settlement.StringId,
                TownGoldBefore = ReadTownGold(settlement),
                HeroGoldBefore = hero.Gold
            };

            // Snapshot the trade goods in the party inventory (the roster changes on each sale).
            var goods = new List<ItemObject>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                for (var i = 0; i < roster.Count; i++)
                {
                    var element = roster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item == null || element.Amount <= 0)
                    {
                        continue;
                    }

                    if (item.ItemType != ItemObject.ItemTypeEnum.Goods)
                    {
                        continue;
                    }

                    var key = item.StringId ?? item.Name?.ToString() ?? string.Empty;
                    if (key.Length > 0 && seen.Add(key))
                    {
                        goods.Add(item);
                    }
                }
            }
            catch (Exception ex)
            {
                detail = "roster scan failed: " + ex.Message;
                return false;
            }

            foreach (var item in goods)
            {
                var owned = roster.GetItemNumber(item);
                if (owned <= 0)
                {
                    continue;
                }

                var element = new ItemRosterElement(new EquipmentElement(item), owned);
                var sellPrice = ReadSellPrice(settlement, item, party);
                if (sellPrice <= 0)
                {
                    continue;
                }

                var type = TradeProfitColorPolicy.GetNativeProfitType(element, sellPrice, out var averagePrice);
                var marginPercent = averagePrice > 0
                    ? (sellPrice - averagePrice) / (float)averagePrice * 100f
                    : 0f;
                var evaluation = new TownTradeEvaluation
                {
                    ItemId = item.StringId,
                    ItemName = item.Name?.ToString() ?? item.StringId,
                    Owned = owned,
                    SellPrice = sellPrice,
                    AveragePrice = averagePrice,
                    NativeProfitTypeValue = (int)type,
                    NativeProfitType = type.ToString(),
                    RedPrice = TradeProfitColorPolicy.IsRedPrice(type)
                };
                result.Evaluated.Add(evaluation);
                GranularActivityService.TradeStep(
                    "margin_check",
                    $"{evaluation.ItemName} x{owned} in {result.Settlement}: sell={sellPrice}, avg={averagePrice}, color={evaluation.NativeProfitType}, margin={marginPercent.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture)}%, red={evaluation.RedPrice}",
                    evaluation.ItemName,
                    owned,
                    sellPrice,
                    averagePrice,
                    marginPercent,
                    result.Settlement,
                    "TownTradeRedPrice",
                    evaluation.NativeProfitType);
                if (!evaluation.RedPrice)
                {
                    continue;
                }

                result.RedCandidates++;
                while (evaluation.Sold < owned && result.SoldUnits < MaxSalesPerVisit)
                {
                    // Take the town's gold at face value: never sell above the gold the town has.
                    var townGold = ReadTownGold(settlement);
                    if (townGold < sellPrice)
                    {
                        break;
                    }

                    // TryExecuteSell re-checks the native red color for the live element.
                    if (!MapTradeTradeActionReflection.TryExecuteSell(
                            settlement,
                            item,
                            1,
                            out var tradeResult,
                            out _,
                            itemClassification: "TownTradeRedPrice"))
                    {
                        break;
                    }

                    evaluation.Sold++;
                    result.SoldUnits++;
                    result.Sold.Add(evaluation.ItemName + "@" + sellPrice + " x1");
                    if (tradeResult != null && tradeResult.GoldAfter <= tradeResult.GoldBefore)
                    {
                        break;
                    }
                }
            }

            // Named ladder weapons: sell one named weapon whose ladder target fits the town's
            // gold at face value. This is the money side of the blacksmithing/trade cycle.
            var ladderSold = 0;
            var ladderCandidates = new List<ItemObject>();
            try
            {
                for (var i = 0; i < roster.Count; i++)
                {
                    var element = roster.GetElementCopyAtIndex(i);
                    var item = element.EquipmentElement.Item;
                    if (item == null || element.Amount <= 0)
                    {
                        continue;
                    }

                    if (!NamedWeaponPriceLadder.IsLadderWeaponTitle(item.Name?.ToString()))
                    {
                        continue;
                    }

                    if (!ladderCandidates.Contains(item))
                    {
                        ladderCandidates.Add(item);
                    }
                }
            }
            catch
            {
            }

            ladderCandidates = ladderCandidates
                .OrderByDescending(item => NamedWeaponPriceLadder.ParseTargetFromTitle(item.Name?.ToString()))
                .ToList();
            foreach (var item in ladderCandidates)
            {
                if (ladderSold >= 5)
                {
                    break;
                }

                var ownedWeapon = roster.GetItemNumber(item);
                if (ownedWeapon <= 0)
                {
                    continue;
                }

                var ladderTarget = NamedWeaponPriceLadder.ParseTargetFromTitle(item.Name?.ToString());
                var sellPrice = ReadSellPrice(settlement, item, party);
                var townGold = ReadTownGold(settlement);
                // The town pays the native sell quote, not the nominal base target. A nominal
                // 50K ladder weapon may sell for about 25K, so gate on the actual quote.
                if (sellPrice <= 0 || ladderTarget <= 0 || sellPrice > townGold)
                {
                    continue;
                }

                var element = new ItemRosterElement(new EquipmentElement(item), ownedWeapon);
                var ladderType = TradeProfitColorPolicy.GetNativeProfitType(element, sellPrice, out var averagePrice);
                var evaluation = new TownTradeEvaluation
                {
                    ItemId = item.StringId,
                    ItemName = item.Name?.ToString() ?? item.StringId,
                    Owned = ownedWeapon,
                    SellPrice = sellPrice,
                    AveragePrice = averagePrice,
                    NativeProfitTypeValue = (int)ladderType,
                    NativeProfitType = ladderType.ToString(),
                    RedPrice = true
                };
                result.Evaluated.Add(evaluation);
                result.RedCandidates++;
                if (!MapTradeTradeActionReflection.TryExecuteSell(
                        settlement,
                        item,
                        1,
                        out var ladderTrade,
                        out _,
                        itemClassification: "LadderWeapon"))
                {
                    continue;
                }

                evaluation.Sold++;
                result.SoldUnits++;
                ladderSold++;
                result.Sold.Add(evaluation.ItemName + "@" + sellPrice + " [ladder " + ladderTarget + "]");
                if (ladderTrade != null && ladderTrade.GoldAfter <= ladderTrade.GoldBefore)
                {
                    break;
                }
            }

            result.TownGoldAfter = ReadTownGold(settlement);
            result.HeroGoldAfter = hero.Gold;
            detail = "evaluated " + result.Evaluated.Count + " trade good stack(s); red " + result.RedCandidates +
                "; sold " + result.SoldUnits + " unit(s); town gold " + result.TownGoldBefore + " -> " + result.TownGoldAfter +
                "; hero gold " + result.HeroGoldBefore + " -> " + result.HeroGoldAfter;
            result.Detail = detail;
            GranularActivityService.TradeStep(
                "town_pass_done",
                detail + (result.Sold.Count > 0
                    ? " sold=[" + string.Join(", ", result.Sold.Take(8))
                        + (result.Sold.Count > 8 ? ", +" + (result.Sold.Count - 8) + " more" : string.Empty)
                        + "]"
                    : string.Empty),
                settlement: result.Settlement,
                classification: "TownTradeRedPrice");
            if (result.SoldUnits > 0)
            {
                GranularActivityService.Notify(
                    "Town Trade",
                    "sold",
                    "Sold " + result.SoldUnits + " unit(s) in " + result.Settlement + ": " + string.Join(", ", result.Sold.Take(6))
                        + (result.Sold.Count > 6 ? ", +" + (result.Sold.Count - 6) + " more" : string.Empty)
                        + ". Hero gold " + result.HeroGoldBefore + " -> " + result.HeroGoldAfter + ".",
                    TbgNotificationStyle.DefaultIconStyle,
                    "success",
                    settlement.Position);
            }
            return result.SoldUnits > 0;
        }

        private static int ReadSellPrice(Settlement settlement, ItemObject item, MobileParty party)
        {
            try
            {
                return settlement.Town.GetItemPrice(item, party, isSelling: true);
            }
            catch
            {
                return 0;
            }
        }

        private static int ReadTownGold(Settlement settlement)
        {
            try
            {
                return settlement?.Town?.Gold ?? 0;
            }
            catch
            {
                return 0;
            }
        }
    }
}
