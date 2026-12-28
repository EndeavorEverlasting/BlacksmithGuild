using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.Workshops;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.Library;
using TaleWorlds.ObjectSystem;

namespace BlacksmithGuild.Market
{
    // Read-only goods price and stock time series for this campaign.
    //
    // Sampling policy (same cadence as the workshop profit watch):
    //  - every town's trade goods are sampled when the map becomes ready, on each daily tick,
    //    and on a manual snapshot / console command;
    //  - town entry samples that town as well.
    //
    // Each row records the price the player sees (Town.GetItemPrice buy/sell), the town roster
    // stock, the item base value, town prosperity, and war state. A delta row compares with the
    // previous sample of the same settlement + item:
    //    elapsedDays = campaignDay - previousCampaignDay
    //    buyPriceDelta = buyPrice - previousBuyPrice
    //    sellPriceDelta = sellPrice - previousSellPrice
    //    stockDelta = stock - previousStock
    // The service sends no game input and mutates no game state. It writes two files in the game
    // root: BlacksmithGuild_GoodsPriceWatch.json (latest trend view) and
    // BlacksmithGuild_GoodsPriceLog.jsonl (append-only observation log).
    //
    // Native Bannerlord console commands (easy to type):
    //    tbg.prices            goods price trend and scarcity phase
    //    tbg.prices <item>     one good: trend, cheapest buy towns, best sell towns
    //    tbg.economy           phase + top price moves + top workshop purchase candidates
    public static class GoodsPriceWatchService
    {
        public const string SnapshotNowCommand = "GoodsPriceSnapshotNow";
        public const string PriceTrendsConsoleCommand = "tbg.prices";
        public const string EconomyConsoleCommand = "tbg.economy";
        public const string ObservationSchema = "tbg.goods-price-observation/v1";
        public const string ReportSchema = "tbg.goods-price-watch/v1";
        public const string ReportFileName = "BlacksmithGuild_GoodsPriceWatch.json";
        public const string LogFileName = "BlacksmithGuild_GoodsPriceLog.jsonl";

        private const double MinElapsedDays = 0.001;
        private const double MinTrendDays = 0.5;
        private const double TrendThresholdPct = 3.0;
        private const int MaxWarnings = 20;

        private static readonly object Sync = new object();
        private static readonly string ReportPath = Path.Combine(BasePath.Name, ReportFileName);
        private static readonly string LogPath = Path.Combine(BasePath.Name, LogFileName);
        private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
        private static readonly Dictionary<string, GoodsPriceObservation> PriorByKey =
            new Dictionary<string, GoodsPriceObservation>(StringComparer.OrdinalIgnoreCase);
        private static readonly Dictionary<string, GoodsPriceObservation> FirstByKey =
            new Dictionary<string, GoodsPriceObservation>(StringComparer.OrdinalIgnoreCase);
        private static readonly List<string> Warnings = new List<string>();
        private static List<ItemObject> _trackedItems;
        private static bool _initialized;
        private static bool _enabled;
        private static int _generation;
        private static int _observationCount;
        private static string _lastTownVisitKey;

        public static bool Enabled => _enabled;
        public static int Generation => _generation;
        public static int ObservationCount => _observationCount;
        public static string ReportFile => ReportFileName;
        public static string LogFile => LogFileName;

        public static void OnCampaignMapReady()
        {
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null)
                {
                    return;
                }

                lock (Sync)
                {
                    EnsureInitialized();
                    ObserveAllTownsLocked("map_ready_all_towns");
                    WriteReportLocked();
                }
            }
            catch (Exception ex)
            {
                RecordWarning("map-ready failed: " + ex.Message);
            }
        }

        public static void OnSettlementEntered(MobileParty party, Settlement settlement, Hero hero)
        {
            try
            {
                if (party == null || !party.IsMainParty)
                {
                    return;
                }

                if (settlement == null || settlement.Town == null)
                {
                    return;
                }

                if (Campaign.Current == null || Hero.MainHero == null)
                {
                    return;
                }

                lock (Sync)
                {
                    EnsureInitialized();
                    var day = ReadCampaignDay();
                    var visitKey = settlement.StringId + "|" + day.ToString("F4", Invariant);
                    if (string.Equals(visitKey, _lastTownVisitKey, StringComparison.Ordinal))
                    {
                        return;
                    }

                    _lastTownVisitKey = visitKey;
                    var before = _observationCount;
                    ObserveTownLocked(settlement.Town, "town_visit");
                    if (_observationCount != before)
                    {
                        WriteReportLocked();
                    }
                }
            }
            catch (Exception ex)
            {
                RecordWarning("settlement-entered failed: " + ex.Message);
            }
        }

        public static void OnDailyTick()
        {
            try
            {
                if (Campaign.Current == null || Hero.MainHero == null)
                {
                    return;
                }

                lock (Sync)
                {
                    EnsureInitialized();
                    var before = _observationCount;
                    ObserveAllTownsLocked("daily_all_towns");
                    if (_observationCount != before)
                    {
                        WriteReportLocked();
                    }
                }
            }
            catch (Exception ex)
            {
                RecordWarning("daily-tick failed: " + ex.Message);
            }
        }

        public static bool RunSnapshotNow(string trigger = "manual_all_towns")
        {
            if (Campaign.Current == null || Hero.MainHero == null)
            {
                DebugLogger.Test("[TBG PRICES] snapshot blocked: campaign not ready.", showInGame: false);
                return false;
            }

            try
            {
                lock (Sync)
                {
                    EnsureInitialized();
                    ObserveAllTownsLocked(string.IsNullOrWhiteSpace(trigger) ? "manual_all_towns" : trigger);
                    WriteReportLocked();
                }

                DebugLogger.Test(
                    $"[TBG PRICES] snapshot generation={_generation} observations={_observationCount}",
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                RecordWarning("manual snapshot failed: " + ex.Message);
                DebugLogger.Test("[TBG PRICES] snapshot failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        public static GoodsPriceWatchSummary GetSummary()
        {
            lock (Sync)
            {
                var trends = BuildItemTrendsLocked();
                var phase = BuildPhase(trends);
                return new GoodsPriceWatchSummary
                {
                    Generation = _generation,
                    ObservationCount = _observationCount,
                    TrackedItems = trends.Count,
                    TrackedTownItems = PriorByKey.Count,
                    Phase = phase,
                    ReportPath = ReportFileName,
                    LogPath = LogFileName,
                    Warnings = new List<string>(Warnings)
                };
            }
        }

        // Read-only native console command: tbg.prices [item]
        [CommandLineFunctionality.CommandLineArgumentFunction("prices", "tbg")]
        public static string PricesNativeConsoleCommand(List<string> arguments)
        {
            var query = JoinArguments(arguments);
            if (Campaign.Current == null || Hero.MainHero == null)
            {
                return "[TBG] Goods prices: campaign not ready.";
            }

            RunSnapshotNow("console_tbg_prices");
            lock (Sync)
            {
                EnsureInitialized();
                return BuildPricesConsoleTextLocked(query);
            }
        }

        // Read-only native console command: tbg.economy
        [CommandLineFunctionality.CommandLineArgumentFunction("economy", "tbg")]
        public static string EconomyNativeConsoleCommand(List<string> arguments)
        {
            if (Campaign.Current == null || Hero.MainHero == null)
            {
                return "[TBG] Economy: campaign not ready.";
            }

            RunSnapshotNow("console_tbg_economy");
            WorkshopProfitWatchService.RunSnapshotNow();
            lock (Sync)
            {
                EnsureInitialized();
                var builder = new StringBuilder();
                builder.AppendLine("[TBG] Economy snapshot (read-only; samples every town)");
                builder.AppendLine(BuildPhaseLineLocked());
                builder.AppendLine();
                builder.AppendLine("Goods price movers (average buy price vs first sample):");
                AppendMoverLines(builder, BuildItemTrendsLocked(), 8);
                builder.AppendLine();
                builder.AppendLine("Scarce goods (stocked towns / sampled towns):");
                AppendScarceLines(builder, BuildItemTrendsLocked(), 8);
                builder.AppendLine();
                builder.AppendLine("Top workshop purchase candidates (net capital change per day):");
                var candidates = WorkshopProfitWatchService.GetTopPurchaseCandidates(10);
                if (candidates.Count == 0)
                {
                    builder.AppendLine("  none yet (need two samples of the same town + workshop)");
                }
                else
                {
                    var rank = 1;
                    foreach (var candidate in candidates)
                    {
                        builder.AppendLine(
                            $"  {rank,2}. {candidate.Town} {candidate.Business}  {FormatSigned(candidate.NetPerDayWeighted, 1)}/day  {candidate.DaysObserved.ToString("0.0", Invariant)}d  {candidate.Confidence}");
                        rank++;
                    }
                }

                builder.Append("Tip: tbg.prices shows the full goods list; tbg.prices <item> shows towns.");
                return builder.ToString();
            }
        }

        private static void EnsureInitialized()
        {
            if (_initialized)
            {
                return;
            }

            _initialized = true;
            _enabled = true;
            try
            {
                if (!File.Exists(LogPath))
                {
                    return;
                }

                foreach (var line in File.ReadLines(LogPath))
                {
                    if (string.IsNullOrWhiteSpace(line))
                    {
                        continue;
                    }

                    var prior = TryParsePriorLine(line);
                    if (prior == null)
                    {
                        continue;
                    }

                    PriorByKey[prior.Key] = prior;
                    if (!FirstByKey.ContainsKey(prior.Key))
                    {
                        FirstByKey[prior.Key] = prior;
                    }
                }
            }
            catch (Exception ex)
            {
                RecordWarningLocked("init log read failed: " + ex.Message);
            }

            DebugLogger.Test(
                $"[TBG PRICES] goods price watch initialized; tracked town items={PriorByKey.Count}",
                showInGame: false);
        }

        private static List<ItemObject> GetTrackedItemsLocked()
        {
            if (_trackedItems != null)
            {
                return _trackedItems;
            }

            var items = new List<ItemObject>();
            try
            {
                var manager = MBObjectManager.Instance;
                if (manager != null)
                {
                    foreach (var item in manager.GetObjectTypeList<ItemObject>())
                    {
                        if (item == null || string.IsNullOrEmpty(item.StringId))
                        {
                            continue;
                        }

                        if (!MarketIntelligenceService.IsTradeGood(item) || item.Value <= 0)
                        {
                            continue;
                        }

                        items.Add(item);
                    }
                }
            }
            catch (Exception ex)
            {
                RecordWarningLocked("trade good list failed: " + ex.Message);
            }

            _trackedItems = items
                .GroupBy(x => x.StringId, StringComparer.OrdinalIgnoreCase)
                .Select(g => g.First())
                .OrderBy(x => x.StringId, StringComparer.OrdinalIgnoreCase)
                .ToList();
            return _trackedItems;
        }

        private static void ObserveAllTownsLocked(string trigger)
        {
            var day = ReadCampaignDay();
            var items = GetTrackedItemsLocked();
            if (items.Count == 0)
            {
                return;
            }

            foreach (var town in Town.AllTowns)
            {
                if (town == null)
                {
                    continue;
                }

                var settlement = town.Settlement;
                if (settlement == null || string.IsNullOrEmpty(settlement.StringId))
                {
                    continue;
                }

                RecordTownPricesLocked(settlement, town, items, day, trigger);
            }
        }

        private static void ObserveTownLocked(Town town, string trigger)
        {
            if (town == null)
            {
                return;
            }

            var settlement = town.Settlement;
            if (settlement == null || string.IsNullOrEmpty(settlement.StringId))
            {
                return;
            }

            var items = GetTrackedItemsLocked();
            if (items.Count == 0)
            {
                return;
            }

            RecordTownPricesLocked(settlement, town, items, ReadCampaignDay(), trigger);
        }

        private static void RecordTownPricesLocked(
            Settlement settlement,
            Town town,
            IReadOnlyList<ItemObject> items,
            double day,
            string trigger)
        {
            var party = MobileParty.MainParty;
            if (party == null)
            {
                return;
            }

            int prosperity;
            try
            {
                prosperity = (int)Math.Round(town.Prosperity);
            }
            catch
            {
                prosperity = 0;
            }

            string warState;
            bool? playerAtWar;
            int? warKingdomCount;
            try
            {
                warState = TownWarStateResolver.Resolve(town, out playerAtWar, out warKingdomCount);
            }
            catch
            {
                warState = "unknown";
                playerAtWar = null;
                warKingdomCount = null;
            }

            var roster = settlement.ItemRoster;
            var townName = settlement.Name != null ? settlement.Name.ToString() : settlement.StringId;
            foreach (var item in items)
            {
                try
                {
                    var stock = MarketIntelligenceService.GetStockCount(roster, item);
                    int buy;
                    int sell;
                    var hasPrice = MarketIntelligenceService.TryGetPrices(town, item, party, out buy, out sell);
                    if (!hasPrice && stock <= 0)
                    {
                        continue;
                    }

                    RecordPriceLocked(
                        settlement,
                        townName,
                        item,
                        day,
                        trigger,
                        prosperity,
                        warState,
                        playerAtWar,
                        warKingdomCount,
                        buy,
                        sell,
                        stock);
                }
                catch (Exception ex)
                {
                    RecordWarningLocked("price read failed: " + ex.Message);
                }
            }
        }

        private static void RecordPriceLocked(
            Settlement settlement,
            string townName,
            ItemObject item,
            double day,
            string trigger,
            int prosperity,
            string warState,
            bool? playerAtWar,
            int? warKingdomCount,
            int buyPrice,
            int sellPrice,
            int stock)
        {
            var itemId = item.StringId;
            if (string.IsNullOrEmpty(itemId))
            {
                return;
            }

            var itemName = item.Name != null ? item.Name.ToString() : itemId;
            var baseValue = item.Value;
            var key = BuildPriorKey(settlement.StringId, itemId);

            GoodsPriceObservation prior;
            PriorByKey.TryGetValue(key, out prior);

            string baselineReason = null;
            var hasBaseline = false;
            double? elapsedDays = null;
            int? buyPriceDelta = null;
            int? sellPriceDelta = null;
            int? stockDelta = null;
            double? previousDay = null;
            int? previousBuyPrice = null;
            int? previousSellPrice = null;
            int? previousStock = null;

            if (prior == null)
            {
                baselineReason = "first_observation";
            }
            else if (day < prior.CampaignDay - MinElapsedDays)
            {
                baselineReason = "time_regression";
            }
            else
            {
                var elapsed = day - prior.CampaignDay;
                if (elapsed < MinElapsedDays)
                {
                    // Too close to the previous sample; skip to avoid duplicate same-day rows.
                    return;
                }

                hasBaseline = true;
                elapsedDays = Math.Round(elapsed, 4);
                previousDay = prior.CampaignDay;
                previousBuyPrice = prior.BuyPrice;
                previousSellPrice = prior.SellPrice;
                previousStock = prior.Stock;
                buyPriceDelta = buyPrice - prior.BuyPrice;
                sellPriceDelta = sellPrice - prior.SellPrice;
                stockDelta = stock - prior.Stock;
            }

            var observedAtUtc = DateTime.UtcNow;
            var observation = new GoodsPriceObservation
            {
                Key = key,
                ObservationId = settlement.StringId + "|" + itemId + "|" + observedAtUtc.Ticks.ToString(Invariant) + "|" + (trigger ?? string.Empty),
                ObservedAtUtc = observedAtUtc.ToString("o", Invariant),
                CampaignDay = Math.Round(day, 4),
                Trigger = trigger ?? string.Empty,
                SettlementId = settlement.StringId,
                Town = townName,
                ItemId = itemId,
                ItemName = itemName,
                BaseValue = baseValue,
                BuyPrice = buyPrice,
                SellPrice = sellPrice,
                Stock = stock,
                Prosperity = prosperity,
                WarState = warState,
                PlayerAtWar = playerAtWar,
                WarKingdomCount = warKingdomCount,
                HasBaseline = hasBaseline,
                BaselineReason = baselineReason,
                PreviousCampaignDay = previousDay,
                PreviousBuyPrice = previousBuyPrice,
                PreviousSellPrice = previousSellPrice,
                PreviousStock = previousStock,
                ElapsedDays = elapsedDays,
                BuyPriceDelta = buyPriceDelta,
                SellPriceDelta = sellPriceDelta,
                StockDelta = stockDelta
            };

            if (!FirstByKey.ContainsKey(key))
            {
                FirstByKey[key] = observation;
            }

            PriorByKey[key] = observation;
            _observationCount++;
            _generation++;
            AppendLogLocked(observation);
            if (prior == null)
            {
                DebugLogger.Test(
                    $"[TBG PRICES] baseline town={observation.Town} item={observation.ItemId} day={observation.CampaignDay} buy={observation.BuyPrice} stock={observation.Stock}",
                    showInGame: false);
            }
        }

        private static List<GoodsItemTrend> BuildItemTrendsLocked()
        {
            var trends = new List<GoodsItemTrend>();
            var byItem = PriorByKey.Values
                .GroupBy(x => x.ItemId, StringComparer.OrdinalIgnoreCase)
                .OrderBy(g => g.Key, StringComparer.OrdinalIgnoreCase);

            foreach (var group in byItem)
            {
                var latestRows = group.ToList();
                var latest = latestRows[0];
                var trend = new GoodsItemTrend
                {
                    ItemId = latest.ItemId,
                    ItemName = latest.ItemName,
                    BaseValue = latest.BaseValue,
                    TownsObserved = latestRows.Count,
                    TownsStocked = latestRows.Count(x => x.Stock > 0),
                    LatestTotalStock = latestRows.Sum(x => x.Stock)
                };

                var buyPrices = latestRows.Where(x => x.BuyPrice > 0).Select(x => (double)x.BuyPrice).ToList();
                var sellPrices = latestRows.Where(x => x.SellPrice > 0).Select(x => (double)x.SellPrice).ToList();
                if (buyPrices.Count > 0)
                {
                    trend.LatestAvgBuyPrice = Math.Round(buyPrices.Average(), 2);
                    if (trend.BaseValue > 0)
                    {
                        trend.PriceVsBasePct = Math.Round((buyPrices.Average() - trend.BaseValue) / trend.BaseValue * 100.0, 2);
                    }
                }

                if (sellPrices.Count > 0)
                {
                    trend.LatestAvgSellPrice = Math.Round(sellPrices.Average(), 2);
                }

                var priceChanges = new List<double>();
                double firstStockSum = 0;
                double latestStockSum = 0;
                double maxWindow = 0;
                var matched = 0;
                foreach (var row in latestRows)
                {
                    GoodsPriceObservation first;
                    if (!FirstByKey.TryGetValue(row.Key, out first))
                    {
                        continue;
                    }

                    var window = row.CampaignDay - first.CampaignDay;
                    if (window < MinTrendDays)
                    {
                        continue;
                    }

                    matched++;
                    if (window > maxWindow)
                    {
                        maxWindow = window;
                    }

                    if (first.BuyPrice > 0 && row.BuyPrice > 0)
                    {
                        priceChanges.Add((row.BuyPrice - first.BuyPrice) / (double)first.BuyPrice * 100.0);
                    }

                    firstStockSum += first.Stock;
                    latestStockSum += row.Stock;
                }

                trend.MatchedTowns = matched;
                trend.MatchedFirstStock = firstStockSum;
                trend.MatchedLatestStock = latestStockSum;
                if (matched > 0)
                {
                    trend.WindowDays = Math.Round(maxWindow, 2);
                }

                if (priceChanges.Count > 0)
                {
                    trend.PriceChangePct = Math.Round(priceChanges.Average(), 2);
                    trend.Trend = trend.PriceChangePct > TrendThresholdPct
                        ? "rising"
                        : trend.PriceChangePct < -TrendThresholdPct ? "falling" : "stable";
                }
                else
                {
                    trend.Trend = "insufficient_history";
                }

                if (matched > 0 && firstStockSum > 0)
                {
                    trend.StockChangePct = Math.Round((latestStockSum - firstStockSum) / firstStockSum * 100.0, 2);
                    trend.StockTrend = trend.StockChangePct < -TrendThresholdPct
                        ? "shrinking"
                        : trend.StockChangePct > TrendThresholdPct ? "growing" : "stable";
                }
                else
                {
                    trend.StockTrend = "insufficient_history";
                }

                var stockedRatio = trend.TownsObserved > 0 ? trend.TownsStocked / (double)trend.TownsObserved : 0d;
                trend.Scarcity = stockedRatio < 0.5
                    ? "scarce"
                    : stockedRatio < 0.85 ? "normal" : "abundant";
                trends.Add(trend);
            }

            return trends
                .OrderBy(x => x.ItemId, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        private static GoodsPricePhase BuildPhase(IReadOnlyList<GoodsItemTrend> trends)
        {
            var evaluated = trends.Where(x => x.PriceChangePct.HasValue).ToList();
            var phase = new GoodsPricePhase
            {
                EvaluatedItems = evaluated.Count,
                Label = "insufficient_history",
                Summary = "Not enough repeat samples yet. The watch needs samples at least 0.5 campaign days apart."
            };

            if (evaluated.Count == 0)
            {
                return phase;
            }

            var avgPrice = Math.Round(evaluated.Average(x => x.PriceChangePct.Value), 2);
            double firstStock = evaluated.Sum(x => x.MatchedFirstStock);
            double latestStock = evaluated.Sum(x => x.MatchedLatestStock);
            double? stockChange = firstStock > 0
                ? (double?)Math.Round((latestStock - firstStock) / firstStock * 100.0, 2)
                : null;
            var maxWindow = evaluated.Where(x => x.WindowDays.HasValue).Select(x => x.WindowDays.Value).DefaultIfEmpty(0).Max();

            var priceUp = avgPrice > TrendThresholdPct;
            var priceDown = avgPrice < -TrendThresholdPct;
            var stockDown = stockChange.HasValue && stockChange.Value < -TrendThresholdPct;
            var stockUp = stockChange.HasValue && stockChange.Value > TrendThresholdPct;

            string label;
            string summary;
            if (priceUp && stockDown)
            {
                label = "tightening";
                summary = "Prices are rising and stock is shrinking: the scarcity phase.";
            }
            else if (priceUp)
            {
                label = "inflation";
                summary = "Prices are rising while stock is steady or growing.";
            }
            else if (priceDown && stockUp)
            {
                label = "glut";
                summary = "Prices are falling while stock is growing.";
            }
            else if (priceDown)
            {
                label = "deflation";
                summary = "Prices are falling while stock is steady or shrinking.";
            }
            else
            {
                label = "stable";
                summary = "Average prices and stock are within the stable band.";
            }

            phase.Label = label;
            phase.Summary = summary;
            phase.PriceChangePct = avgPrice;
            phase.StockChangePct = stockChange;
            phase.WindowDays = Math.Round(maxWindow, 2);
            return phase;
        }

        private static string BuildPhaseLineLocked()
        {
            var trends = BuildItemTrendsLocked();
            var phase = BuildPhase(trends);
            var window = phase.WindowDays.HasValue ? phase.WindowDays.Value.ToString("0.0", Invariant) + "d" : "n/a";
            var price = phase.PriceChangePct.HasValue ? FormatSigned(phase.PriceChangePct.Value, 1) + "%" : "n/a";
            var stock = phase.StockChangePct.HasValue ? FormatSigned(phase.StockChangePct.Value, 1) + "%" : "n/a";
            return $"Price phase: {phase.Label} (avg price {price}, total stock {stock}, window {window}, items {phase.EvaluatedItems}). {phase.Summary}";
        }

        private static string BuildPricesConsoleTextLocked(string query)
        {
            if (!string.IsNullOrWhiteSpace(query))
            {
                return BuildItemConsoleTextLocked(query.Trim());
            }

            var builder = new StringBuilder();
            builder.AppendLine("[TBG] Goods price trend (read-only; samples every town)");
            builder.AppendLine("  " + BuildPhaseLineLocked());
            builder.AppendLine();
            builder.AppendLine("Rising goods (average buy price vs first sample):");
            AppendMoverLines(builder, BuildItemTrendsLocked(), 10);
            builder.AppendLine();
            builder.AppendLine("Scarce goods (stocked towns / sampled towns):");
            AppendScarceLines(builder, BuildItemTrendsLocked(), 10);
            builder.AppendLine();
            builder.AppendLine("All goods: tbg.prices <item> for towns. Workshop candidates: tbg.economy.");
            return builder.ToString();
        }

        private static void AppendMoverLines(StringBuilder builder, IReadOnlyList<GoodsItemTrend> trends, int max)
        {
            var evaluated = trends.Where(x => x.PriceChangePct.HasValue).ToList();
            if (evaluated.Count == 0)
            {
                builder.AppendLine("  not enough history yet (need samples at least 0.5 days apart)");
                return;
            }

            var rising = evaluated
                .Where(x => x.PriceChangePct.Value > 0)
                .OrderByDescending(x => x.PriceChangePct.Value)
                .Take(max)
                .ToList();
            if (rising.Count == 0)
            {
                builder.AppendLine("  no goods rose in price");
            }
            else
            {
                foreach (var t in rising)
                {
                    builder.AppendLine(
                        $"  {t.ItemName} ({t.ItemId})  {FormatSigned(t.PriceChangePct.Value, 1)}%  avgBuy={(t.LatestAvgBuyPrice.HasValue ? t.LatestAvgBuyPrice.Value.ToString("0.##", Invariant) : "n/a")}  stock={t.LatestTotalStock}  {t.Scarcity} ({t.TownsStocked}/{t.TownsObserved} towns)");
                }
            }

            var falling = evaluated
                .Where(x => x.PriceChangePct.Value < 0)
                .OrderBy(x => x.PriceChangePct.Value)
                .Take(max)
                .ToList();
            if (falling.Count > 0)
            {
                builder.AppendLine("  Falling goods:");
                foreach (var t in falling)
                {
                    builder.AppendLine(
                        $"  {t.ItemName} ({t.ItemId})  {FormatSigned(t.PriceChangePct.Value, 1)}%  avgBuy={(t.LatestAvgBuyPrice.HasValue ? t.LatestAvgBuyPrice.Value.ToString("0.##", Invariant) : "n/a")}  stock={t.LatestTotalStock}  {t.Scarcity} ({t.TownsStocked}/{t.TownsObserved} towns)");
                }
            }
        }

        private static void AppendScarceLines(StringBuilder builder, IReadOnlyList<GoodsItemTrend> trends, int max)
        {
            var scarce = trends
                .Where(x => x.TownsObserved > 0)
                .OrderBy(x => x.TownsStocked / (double)x.TownsObserved)
                .ThenBy(x => x.LatestTotalStock)
                .Take(max)
                .ToList();
            if (scarce.Count == 0)
            {
                builder.AppendLine("  no goods sampled yet");
                return;
            }

            foreach (var t in scarce)
            {
                var stockChange = t.StockChangePct.HasValue ? "  stock " + FormatSigned(t.StockChangePct.Value, 1) + "%" : string.Empty;
                builder.AppendLine(
                    $"  {t.ItemName} ({t.ItemId})  stocked {t.TownsStocked}/{t.TownsObserved} towns  totalStock={t.LatestTotalStock}{stockChange}  {t.Scarcity}");
            }
        }

        private static string BuildItemConsoleTextLocked(string query)
        {
            var trends = BuildItemTrendsLocked();
            var normalized = NormalizeItemQuery(query);
            var exact = trends.FirstOrDefault(x =>
                string.Equals(NormalizeItemQuery(x.ItemId), normalized, StringComparison.OrdinalIgnoreCase)
                || string.Equals(NormalizeItemQuery(x.ItemName), normalized, StringComparison.OrdinalIgnoreCase));
            var matches = exact != null
                ? new List<GoodsItemTrend> { exact }
                : trends.Where(x =>
                    NormalizeItemQuery(x.ItemId).Contains(normalized) || NormalizeItemQuery(x.ItemName).Contains(normalized)).ToList();
            if (matches.Count == 0)
            {
                return "[TBG] No tracked good matches '" + query + "'. Items: " + string.Join(", ", trends.Select(x => x.ItemId));
            }

            if (matches.Count > 1)
            {
                return "[TBG] Ambiguous item '" + query + "'. Matches: " + string.Join(", ", matches.Select(x => x.ItemId));
            }

            var trend = matches[0];
            var builder = new StringBuilder();
            builder.AppendLine($"[TBG] {trend.ItemName} ({trend.ItemId})  baseValue={trend.BaseValue}");
            builder.AppendLine(
                $"  trend={trend.Trend}  price {FormatSignedOrNa(trend.PriceChangePct)}%  stock {FormatSignedOrNa(trend.StockChangePct)}%  window={(trend.WindowDays.HasValue ? trend.WindowDays.Value.ToString("0.0", Invariant) + "d" : "n/a")}  avgBuy={(trend.LatestAvgBuyPrice.HasValue ? trend.LatestAvgBuyPrice.Value.ToString("0.##", Invariant) : "n/a")}  vsBase={FormatSignedOrNa(trend.PriceVsBasePct)}%  stockTrend={trend.StockTrend}  scarcity={trend.Scarcity} ({trend.TownsStocked}/{trend.TownsObserved} towns)");

            var rows = PriorByKey.Values
                .Where(x => string.Equals(x.ItemId, trend.ItemId, StringComparison.OrdinalIgnoreCase))
                .OrderBy(x => x.BuyPrice)
                .ThenBy(x => x.Town, StringComparer.OrdinalIgnoreCase)
                .ToList();
            builder.AppendLine("  Cheapest buy towns (town buy/sell stock war):");
            foreach (var row in rows.Take(8))
            {
                builder.AppendLine($"    {row.Town}  buy={row.BuyPrice} sell={row.SellPrice} stock={row.Stock} {row.WarState}");
            }

            builder.AppendLine("  Best sell towns (town buy/sell stock war):");
            foreach (var row in rows.OrderByDescending(x => x.SellPrice).ThenBy(x => x.Town, StringComparer.OrdinalIgnoreCase).Take(8))
            {
                builder.AppendLine($"    {row.Town}  buy={row.BuyPrice} sell={row.SellPrice} stock={row.Stock} {row.WarState}");
            }

            return builder.ToString();
        }

        private static string NormalizeItemQuery(string value)
        {
            return (value ?? string.Empty).Replace("_", " ").Trim().ToLowerInvariant();
        }

        private static string JoinArguments(List<string> arguments)
        {
            if (arguments == null || arguments.Count == 0)
            {
                return string.Empty;
            }

            return string.Join(" ", arguments).Trim();
        }

        private static string FormatSigned(double value, int decimals)
        {
            var rounded = Math.Round(value, decimals);
            var text = rounded.ToString("0." + new string('#', Math.Max(1, decimals)), Invariant);
            return rounded > 0 ? "+" + text : text;
        }

        private static string FormatSignedOrNa(double? value)
        {
            return value.HasValue ? FormatSigned(value.Value, 1) : "n/a";
        }

        private static int ReadProsperity(Town town)
        {
            try
            {
                return (int)Math.Round(town.Prosperity);
            }
            catch
            {
                return 0;
            }
        }

        private static double ReadCampaignDay()
        {
            try
            {
                return CampaignTime.Now.ToDays;
            }
            catch
            {
                return 0d;
            }
        }

        private static void AppendLogLocked(GoodsPriceObservation o)
        {
            try
            {
                var dir = Path.GetDirectoryName(LogPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                var builder = new StringBuilder();
                builder.Append("{");
                builder.Append("\"schema\":\"").Append(ObservationSchema).Append("\",");
                builder.Append("\"observationId\":\"").Append(Escape(o.ObservationId)).Append("\",");
                builder.Append("\"observedAtUtc\":\"").Append(Escape(o.ObservedAtUtc)).Append("\",");
                builder.Append("\"campaignDay\":").Append(o.CampaignDay.ToString("0.####", Invariant)).Append(",");
                builder.Append("\"trigger\":\"").Append(Escape(o.Trigger)).Append("\",");
                builder.Append("\"settlementId\":\"").Append(Escape(o.SettlementId)).Append("\",");
                builder.Append("\"town\":\"").Append(Escape(o.Town)).Append("\",");
                builder.Append("\"itemId\":\"").Append(Escape(o.ItemId)).Append("\",");
                builder.Append("\"itemName\":\"").Append(Escape(o.ItemName)).Append("\",");
                builder.Append("\"baseValue\":").Append(o.BaseValue.ToString(Invariant)).Append(",");
                builder.Append("\"buyPrice\":").Append(o.BuyPrice.ToString(Invariant)).Append(",");
                builder.Append("\"sellPrice\":").Append(o.SellPrice.ToString(Invariant)).Append(",");
                builder.Append("\"stock\":").Append(o.Stock.ToString(Invariant)).Append(",");
                builder.Append("\"prosperity\":").Append(o.Prosperity.ToString(Invariant)).Append(",");
                builder.Append("\"warState\":\"").Append(Escape(o.WarState)).Append("\",");
                builder.Append("\"playerAtWar\":").Append(NullableBool(o.PlayerAtWar)).Append(",");
                builder.Append("\"warKingdomCount\":").Append(NullableInt(o.WarKingdomCount)).Append(",");
                builder.Append("\"hasBaseline\":").Append(o.HasBaseline ? "true" : "false").Append(",");
                builder.Append("\"baselineReason\":").Append(NullableString(o.BaselineReason)).Append(",");
                builder.Append("\"previousCampaignDay\":").Append(NullableNumber(o.PreviousCampaignDay)).Append(",");
                builder.Append("\"previousBuyPrice\":").Append(NullableInt(o.PreviousBuyPrice)).Append(",");
                builder.Append("\"previousSellPrice\":").Append(NullableInt(o.PreviousSellPrice)).Append(",");
                builder.Append("\"previousStock\":").Append(NullableInt(o.PreviousStock)).Append(",");
                builder.Append("\"elapsedDays\":").Append(NullableNumber(o.ElapsedDays)).Append(",");
                builder.Append("\"buyPriceDelta\":").Append(NullableInt(o.BuyPriceDelta)).Append(",");
                builder.Append("\"sellPriceDelta\":").Append(NullableInt(o.SellPriceDelta)).Append(",");
                builder.Append("\"stockDelta\":").Append(NullableInt(o.StockDelta));
                builder.Append("}");
                File.AppendAllText(LogPath, builder.ToString() + Environment.NewLine, new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                RecordWarningLocked("append log failed: " + ex.Message);
            }
        }

        private static void WriteReportLocked()
        {
            try
            {
                var trends = BuildItemTrendsLocked();
                var phase = BuildPhase(trends);
                var generatedUtc = DateTime.UtcNow.ToString("o", Invariant);
                var latestDay = PriorByKey.Count > 0 ? PriorByKey.Values.Max(x => x.CampaignDay) : 0d;
                var builder = new StringBuilder();
                builder.AppendLine("{");
                builder.AppendLine($"  \"schema\": \"{ReportSchema}\",");
                builder.AppendLine($"  \"generatedUtc\": \"{Escape(generatedUtc)}\",");
                builder.AppendLine($"  \"campaignDay\": {latestDay.ToString("0.####", Invariant)},");
                builder.AppendLine($"  \"generation\": {_generation},");
                builder.AppendLine($"  \"observationCount\": {_observationCount},");
                builder.AppendLine($"  \"trackedTownItems\": {PriorByKey.Count},");
                builder.AppendLine($"  \"trackedItems\": {trends.Count},");
                builder.AppendLine("  \"capturePolicy\": \"map ready, daily tick, and manual snapshot sample every town's trade goods; town entry samples that town; read-only, no game input\",");
                builder.AppendLine("  \"consoleCommands\": [");
                builder.AppendLine($"    \"{PriceTrendsConsoleCommand}\",");
                builder.AppendLine($"    \"{EconomyConsoleCommand}\"");
                builder.AppendLine("  ],");
                builder.AppendLine("  \"consoleCommandNote\": \"tbg.prices [item] prints goods price trend and scarcity; tbg.economy prints phase, movers, scarce goods, and top workshop purchase candidates\",");
                builder.AppendLine("  \"semantics\": {");
                builder.AppendLine("    \"buyPrice\": \"price the player pays to buy the good in that town (Town.GetItemPrice isSelling=false)\",");
                builder.AppendLine("    \"sellPrice\": \"price the player gets when selling the good in that town (Town.GetItemPrice isSelling=true)\",");
                builder.AppendLine("    \"stock\": \"town roster count for the good; zero means the town has none\",");
                builder.AppendLine("    \"priceChangePct\": \"mean per-town buy price change from first sample to latest sample\",");
                builder.AppendLine("    \"stockChangePct\": \"total latest stock vs total first stock over the same matched towns\",");
                builder.AppendLine("    \"phase\": \"tightening when avg price is up more than 3% and stock is down more than 3%; inflation, glut, deflation, stable, or insufficient_history otherwise\"");
                builder.AppendLine("  },");
                builder.AppendLine("  \"phase\": {");
                builder.AppendLine($"    \"label\": \"{Escape(phase.Label)}\",");
                builder.AppendLine($"    \"summary\": \"{Escape(phase.Summary)}\",");
                builder.AppendLine($"    \"priceChangePct\": {NullableNumber(phase.PriceChangePct)},");
                builder.AppendLine($"    \"stockChangePct\": {NullableNumber(phase.StockChangePct)},");
                builder.AppendLine($"    \"windowDays\": {NullableNumber(phase.WindowDays)},");
                builder.AppendLine($"    \"evaluatedItems\": {phase.EvaluatedItems}");
                builder.AppendLine("  },");
                builder.AppendLine("  \"items\": [");
                for (var i = 0; i < trends.Count; i++)
                {
                    var t = trends[i];
                    builder.AppendLine("    {");
                    builder.AppendLine($"      \"itemId\": \"{Escape(t.ItemId)}\",");
                    builder.AppendLine($"      \"itemName\": \"{Escape(t.ItemName)}\",");
                    builder.AppendLine($"      \"baseValue\": {t.BaseValue},");
                    builder.AppendLine($"      \"latestAvgBuyPrice\": {NullableNumber(t.LatestAvgBuyPrice)},");
                    builder.AppendLine($"      \"latestAvgSellPrice\": {NullableNumber(t.LatestAvgSellPrice)},");
                    builder.AppendLine($"      \"latestTotalStock\": {t.LatestTotalStock},");
                    builder.AppendLine($"      \"townsObserved\": {t.TownsObserved},");
                    builder.AppendLine($"      \"townsStocked\": {t.TownsStocked},");
                    builder.AppendLine($"      \"matchedTowns\": {t.MatchedTowns},");
                    builder.AppendLine($"      \"windowDays\": {NullableNumber(t.WindowDays)},");
                    builder.AppendLine($"      \"priceChangePct\": {NullableNumber(t.PriceChangePct)},");
                    builder.AppendLine($"      \"stockChangePct\": {NullableNumber(t.StockChangePct)},");
                    builder.AppendLine($"      \"priceVsBasePct\": {NullableNumber(t.PriceVsBasePct)},");
                    builder.AppendLine($"      \"trend\": \"{Escape(t.Trend)}\",");
                    builder.AppendLine($"      \"stockTrend\": \"{Escape(t.StockTrend)}\",");
                    builder.AppendLine($"      \"scarcity\": \"{Escape(t.Scarcity)}\"");
                    builder.AppendLine(i < trends.Count - 1 ? "    }," : "    }");
                }

                builder.AppendLine("  ],");
                builder.AppendLine("  \"warnings\": [");
                for (var i = 0; i < Warnings.Count; i++)
                {
                    builder.Append("    \"").Append(Escape(Warnings[i])).Append("\"");
                    builder.AppendLine(i < Warnings.Count - 1 ? "," : string.Empty);
                }

                builder.AppendLine("  ]");
                builder.AppendLine("}");
                File.WriteAllText(ReportPath, builder.ToString(), new UTF8Encoding(false));
            }
            catch (Exception ex)
            {
                DebugLogger.Test("[TBG PRICES] failed to write watch report: " + ex.Message, showInGame: false);
            }
        }

        private static string BuildPriorKey(string settlementId, string itemId)
        {
            return settlementId + "|" + itemId;
        }

        private static GoodsPriceObservation TryParsePriorLine(string line)
        {
            var schema = ExtractString(line, "schema");
            if (!string.Equals(schema, ObservationSchema, StringComparison.Ordinal))
            {
                return null;
            }

            var settlementId = ExtractString(line, "settlementId");
            var itemId = ExtractString(line, "itemId");
            var campaignDay = ExtractDouble(line, "campaignDay");
            if (string.IsNullOrEmpty(settlementId) || string.IsNullOrEmpty(itemId) || !campaignDay.HasValue)
            {
                return null;
            }

            return new GoodsPriceObservation
            {
                Key = BuildPriorKey(settlementId, itemId),
                ObservationId = ExtractString(line, "observationId") ?? string.Empty,
                Town = ExtractString(line, "town") ?? settlementId,
                SettlementId = settlementId,
                ItemId = itemId,
                ItemName = ExtractString(line, "itemName") ?? itemId,
                BaseValue = (int)(ExtractDouble(line, "baseValue") ?? 0),
                BuyPrice = (int)(ExtractDouble(line, "buyPrice") ?? 0),
                SellPrice = (int)(ExtractDouble(line, "sellPrice") ?? 0),
                Stock = (int)(ExtractDouble(line, "stock") ?? 0),
                CampaignDay = campaignDay.Value
            };
        }

        private static string ExtractString(string line, string name)
        {
            var match = Regex.Match(line, "\"" + Regex.Escape(name) + "\":\"((?:\\\\.|[^\"\\\\])*)\"");
            if (!match.Success)
            {
                return null;
            }

            return match.Groups[1].Value.Replace("\\\"", "\"").Replace("\\\\", "\\");
        }

        private static double? ExtractDouble(string line, string name)
        {
            var match = Regex.Match(line, "\"" + Regex.Escape(name) + "\":(-?[0-9]+(?:\\.[0-9]+)?)");
            if (!match.Success)
            {
                return null;
            }

            double value;
            if (double.TryParse(match.Groups[1].Value, NumberStyles.Float, Invariant, out value))
            {
                return value;
            }

            return null;
        }

        private static void RecordWarning(string message)
        {
            lock (Sync)
            {
                RecordWarningLocked(message);
            }
        }

        private static void RecordWarningLocked(string message)
        {
            if (string.IsNullOrEmpty(message) || Warnings.Contains(message))
            {
                return;
            }

            Warnings.Add(message);
            while (Warnings.Count > MaxWarnings)
            {
                Warnings.RemoveAt(0);
            }

            DebugLogger.Test("[TBG PRICES] warning: " + message, showInGame: false);
        }

        private static string NullableString(string value)
        {
            return value == null ? "null" : "\"" + Escape(value) + "\"";
        }

        private static string NullableInt(int? value)
        {
            return value.HasValue ? value.Value.ToString(Invariant) : "null";
        }

        private static string NullableBool(bool? value)
        {
            if (!value.HasValue)
            {
                return "null";
            }

            return value.Value ? "true" : "false";
        }

        private static string NullableNumber(double? value)
        {
            return value.HasValue ? value.Value.ToString("0.####", Invariant) : "null";
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }
    }
}
