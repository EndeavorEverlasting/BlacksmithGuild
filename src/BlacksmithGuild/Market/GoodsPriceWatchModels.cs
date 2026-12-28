using System.Collections.Generic;

namespace BlacksmithGuild.Market
{
    // One read-only goods price observation written by the mod for a town + trade good.
    // A baseline row has no delta fields. A delta row compares the current prices and stock
    // with the previous observation of the same settlement + item.
    public sealed class GoodsPriceObservation
    {
        public string Key { get; set; }
        public string ObservationId { get; set; }
        public string ObservedAtUtc { get; set; }
        public double CampaignDay { get; set; }
        public string Trigger { get; set; }
        public string SettlementId { get; set; }
        public string Town { get; set; }
        public string ItemId { get; set; }
        public string ItemName { get; set; }
        public int BaseValue { get; set; }
        public int BuyPrice { get; set; }
        public int SellPrice { get; set; }
        public int Stock { get; set; }
        public int Prosperity { get; set; }
        public string WarState { get; set; }
        public bool? PlayerAtWar { get; set; }
        public int? WarKingdomCount { get; set; }

        public bool HasBaseline { get; set; }
        public string BaselineReason { get; set; }
        public double? PreviousCampaignDay { get; set; }
        public int? PreviousBuyPrice { get; set; }
        public int? PreviousSellPrice { get; set; }
        public int? PreviousStock { get; set; }
        public double? ElapsedDays { get; set; }
        public int? BuyPriceDelta { get; set; }
        public int? SellPriceDelta { get; set; }
        public int? StockDelta { get; set; }
    }

    // Latest trend view of one trade good across all sampled towns.
    public sealed class GoodsItemTrend
    {
        public string ItemId { get; set; }
        public string ItemName { get; set; }
        public int BaseValue { get; set; }
        public double? LatestAvgBuyPrice { get; set; }
        public double? LatestAvgSellPrice { get; set; }
        public int LatestTotalStock { get; set; }
        public int TownsObserved { get; set; }
        public int TownsStocked { get; set; }
        public int MatchedTowns { get; set; }
        public double? WindowDays { get; set; }
        public double? PriceChangePct { get; set; }
        public double? StockChangePct { get; set; }
        public double? PriceVsBasePct { get; set; }
        public string Trend { get; set; }
        public string StockTrend { get; set; }
        public string Scarcity { get; set; }
        public double MatchedFirstStock { get; set; }
        public double MatchedLatestStock { get; set; }
    }

    // Campaign-wide goods price phase: rising prices with shrinking stock is the scarcity phase.
    public sealed class GoodsPricePhase
    {
        public string Label { get; set; }
        public string Summary { get; set; }
        public double? PriceChangePct { get; set; }
        public double? StockChangePct { get; set; }
        public int EvaluatedItems { get; set; }
        public double? WindowDays { get; set; }
    }

    public sealed class GoodsPriceWatchSummary
    {
        public int Generation { get; set; }
        public int ObservationCount { get; set; }
        public int TrackedItems { get; set; }
        public int TrackedTownItems { get; set; }
        public GoodsPricePhase Phase { get; set; } = new GoodsPricePhase();
        public string ReportPath { get; set; }
        public string LogPath { get; set; }
        public List<string> Warnings { get; set; } = new List<string>();
    }
}
