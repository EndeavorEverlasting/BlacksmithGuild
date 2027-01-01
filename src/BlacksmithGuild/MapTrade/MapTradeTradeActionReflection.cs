using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Threading;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Automation;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.SaveSafety;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Settlements;
using TaleWorlds.Core;
using TaleWorlds.ObjectSystem;

namespace BlacksmithGuild.MapTrade
{
    public static class MapTradeTradeActionReflection
    {
        private static int _tradeIterationSeq;

        // Records a real, mod-observed trade iteration to BlacksmithGuild_TradeIterations.jsonl and emits a
        // trade.completed runtime event. Deltas come straight from live gold/inventory reads in TryExecuteBuy;
        // nothing is synthesized. The offline economic-loop certifier counts only rows with a real gold AND
        // inventory delta (FakeGameplayDelta=false). This is the single chokepoint for every proven buy
        // (vanilla driver, autonomous trade route, guild loop, probes, pack-animal buys).
        private static void RecordProvenTradeIteration(MapTradeExecutionResult execution, string direction)
        {
            if (execution == null)
            {
                return;
            }

            var iteration = Interlocked.Increment(ref _tradeIterationSeq);
            MapTradeTradeIterationWriter.Append(new MapTradeIterationRecord
            {
                Iteration = iteration,
                ItemName = execution.ItemName,
                ItemClassification = execution.ItemClassification,
                Direction = direction,
                GoldBefore = execution.GoldBefore,
                GoldAfter = execution.GoldAfter,
                InventoryBefore = execution.InventoryBefore,
                InventoryAfter = execution.InventoryAfter,
                FakeGameplayDelta = false
            });

            var payload = "{\"iteration\":" + iteration
                + ",\"goldDelta\":" + (execution.GoldAfter - execution.GoldBefore)
                + ",\"inventoryDelta\":" + (execution.InventoryAfter - execution.InventoryBefore)
                + ",\"itemName\":\"" + EscapeJson(execution.ItemName) + "\""
                + ",\"itemClassification\":\"" + EscapeJson(execution.ItemClassification) + "\"}";
            AutomationRuntimeEventEmitter.Emit(
                AutomationRuntimeEventEmitter.TradeCompleted,
                reason: direction,
                payloadJson: payload);

            var margin = execution.MarginPercent;
            if (margin == 0f && execution.AveragePrice > 0 && execution.UnitPrice > 0)
            {
                margin = (execution.UnitPrice - execution.AveragePrice) / (float)execution.AveragePrice * 100f;
            }

            var quantity = Math.Abs(execution.InventoryAfter - execution.InventoryBefore);
            var traceDetail = $"{direction} {execution.ItemName} x{quantity} in {execution.SettlementName ?? "settlement"} "
                + $"gold {execution.GoldBefore}->{execution.GoldAfter} delta {execution.GoldDelta} "
                + $"unit={execution.UnitPrice} avg={execution.AveragePrice} margin={margin.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture)}% "
                + $"color={execution.ProfitType ?? "n/a"}";
            GranularActivityService.TradeStep(
                direction + "_done",
                traceDetail,
                execution.ItemName,
                quantity,
                execution.UnitPrice,
                execution.AveragePrice,
                margin,
                execution.SettlementName,
                execution.ItemClassification,
                execution.ProfitType);
            GranularActivityService.ShowConsoleLine("Trade", direction, traceDetail);
        }

        private static string EscapeJson(string value) =>
            (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");
        public static List<string> ProbeApplySignatures()
        {
            var signatures = new List<string>();
            foreach (var typeName in new[]
            {
                "TaleWorlds.CampaignSystem.Actions.BuyItemsAction",
                "TaleWorlds.CampaignSystem.Actions.SellItemsAction"
            })
            {
                var type = ResolveType(typeName);
                if (type == null)
                {
                    signatures.Add($"{typeName}:missing");
                    continue;
                }

                foreach (var method in type.GetMethods(BindingFlags.Public | BindingFlags.Static))
                {
                    if (!string.Equals(method.Name, "Apply", StringComparison.Ordinal))
                    {
                        continue;
                    }

                    var parameters = method.GetParameters();
                    var signature = $"{type.Name}.Apply({string.Join(", ", parameters.Select(p => p.ParameterType.Name))})";
                    signatures.Add(signature);
                }
            }

            return signatures;
        }

        public static bool TryExecuteBuy(
            Settlement settlement,
            ItemObject item,
            int quantity,
            out MapTradeExecutionResult result,
            out string detail,
            string itemClassification = null)
        {
            result = null;
            detail = null;

            if (settlement == null || item == null || quantity <= 0)
            {
                detail = "settlement, item, or quantity invalid";
                return false;
            }

            if (!SaveSafetyClassifier.IsMutationAllowed(out var saveSafetyReason))
            {
                detail = saveSafetyReason;
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
                return false;
            }

            var mainParty = MobileParty.MainParty;
            var hero = Hero.MainHero;
            if (mainParty?.Party == null || hero == null)
            {
                detail = "MainParty or MainHero unavailable";
                return false;
            }

            var goldBefore = hero.Gold;
            var inventoryBefore = GetItemCount(mainParty, item);
            var settlementName = settlement.Name?.ToString() ?? settlement.StringId;
            var buyPrice = 0;
            try
            {
                buyPrice = settlement.Town != null
                    ? settlement.Town.GetItemPrice(item, mainParty, isSelling: false)
                    : 0;
            }
            catch
            {
            }

            var buyAverage = 0;
            try
            {
                TradeProfitColorPolicy.TryReadAveragePrice(
                    new ItemRosterElement(new EquipmentElement(item), Math.Max(1, quantity)),
                    buyPrice,
                    out buyAverage);
            }
            catch
            {
            }

            var buyMargin = buyAverage > 0 && buyPrice > 0
                ? (buyAverage - buyPrice) / (float)buyAverage * 100f
                : 0f;
            var buyName = item.Name?.ToString() ?? item.StringId;
            GranularActivityService.TradeStep(
                "buy_start",
                $"buying {buyName} x{quantity} in {settlementName} at {buyPrice} each (avg {buyAverage}, margin {buyMargin.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture)}%)",
                buyName,
                quantity,
                buyPrice,
                buyAverage,
                buyMargin,
                settlementName,
                itemClassification,
                "Buy");

            AutomationRuntimeEventEmitter.Emit(
                AutomationRuntimeEventEmitter.TradeStarted,
                reason: "buy",
                payloadJson: "{\"itemId\":\"" + EscapeJson(item.StringId) + "\",\"quantity\":" + quantity + "}");

            if (TryInvokeBuyItemsAction(mainParty.Party, settlement, item, quantity, out var methodUsed)
                || TryInvokeSellItemsActionBuy(mainParty.Party, settlement, item, quantity, out methodUsed))
            {
                var goldAfter = hero.Gold;
                var inventoryAfter = GetItemCount(mainParty, item);
                var goldDelta = goldAfter - goldBefore;
                var inventoryDelta = inventoryAfter - inventoryBefore;

                result = new MapTradeExecutionResult
                {
                    GoldBefore = goldBefore,
                    GoldAfter = goldAfter,
                    GoldDelta = goldDelta,
                    ItemId = item.StringId,
                    ItemName = item.Name?.ToString() ?? item.StringId,
                    QuantityBought = inventoryDelta,
                    InventoryBefore = inventoryBefore,
                    InventoryAfter = inventoryAfter,
                    ExecutionMethod = methodUsed,
                    ItemClassification = string.IsNullOrWhiteSpace(itemClassification) ? "Ordinary" : itemClassification,
                    SettlementName = settlementName,
                    UnitPrice = buyPrice,
                    AveragePrice = buyAverage,
                    MarginPercent = buyMargin,
                    ProfitType = "Buy"
                };

                if (inventoryDelta > 0 && goldDelta < 0)
                {
                    detail = $"buy verified via {methodUsed}: gold {goldDelta}, items +{inventoryDelta}";
                    RecordProvenTradeIteration(result, "buy");
                    return true;
                }

                detail = $"{methodUsed} invoked but delta not proven (gold {goldDelta}, items {inventoryDelta})";
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
                return false;
            }

            detail = detail ?? "no applicable BuyItemsAction/SellItemsAction Apply overload succeeded";
            AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
            return false;
        }

        /// <summary>
        /// Sells an item from the main party to a town through the native SellItemsAction.
        /// Profit-only gate: the native price color of the item must be red (HighProfit:
        /// average purchase price &lt; sell price * 0.8) or the sale is blocked. The town's gold
        /// is taken at face value (read only, never modified): the sale never exceeds the
        /// gold the town has, and nothing calls ChangeGold directly.
        /// </summary>
        public static bool TryExecuteSell(
            Settlement settlement,
            ItemObject item,
            int quantity,
            out MapTradeExecutionResult result,
            out string detail,
            string itemClassification = null)
        {
            result = null;
            detail = null;

            if (settlement?.Town == null || item == null || quantity <= 0)
            {
                detail = "settlement, item, or quantity invalid";
                return false;
            }

            if (!SaveSafetyClassifier.IsMutationAllowed(out var saveSafetyReason))
            {
                detail = saveSafetyReason;
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
                return false;
            }

            var mainParty = MobileParty.MainParty;
            var hero = Hero.MainHero;
            if (mainParty?.Party == null || mainParty.ItemRoster == null || hero == null)
            {
                detail = "MainParty or MainHero unavailable";
                return false;
            }

            var owned = GetItemCount(mainParty, item);
            if (owned <= 0)
            {
                detail = "item not in main party inventory";
                return false;
            }

            if (quantity > owned)
            {
                quantity = owned;
            }

            int sellPrice;
            try
            {
                sellPrice = settlement.Town.GetItemPrice(item, mainParty, isSelling: true);
            }
            catch
            {
                sellPrice = 0;
            }

            if (sellPrice <= 0)
            {
                detail = "native sell price unavailable";
                return false;
            }

            // Profit-only rule: never sell when the native price color is not red.
            // Named ladder weapons are the money side of the trade lifecycle: they are sold at
            // their native sell price to a town that can pay the ladder target at face value
            // (the target is never above the town's gold). Every other item keeps the red gate.
            var element = new ItemRosterElement(item, quantity);
            var profitType = TradeProfitColorPolicy.GetNativeProfitType(element, sellPrice, out var averagePrice);
            var sellName = item.Name?.ToString() ?? item.StringId;
            var settlementName = settlement.Name?.ToString() ?? settlement.StringId;
            var sellMargin = averagePrice > 0
                ? (sellPrice - averagePrice) / (float)averagePrice * 100f
                : 0f;
            var isLadderWeapon = string.Equals(itemClassification, "LadderWeapon", StringComparison.OrdinalIgnoreCase)
                && NamedWeaponPriceLadder.IsLadderWeaponTitle(item.Name?.ToString());
            if (!isLadderWeapon && !TradeProfitColorPolicy.IsRedPrice(profitType))
            {
                detail = "blocked: native price color is not red (profitType=" + profitType +
                    ", averagePrice=" + averagePrice + ", sellPrice=" + sellPrice + ")";
                GranularActivityService.TradeStep(
                    "sell_blocked",
                    $"not selling {sellName} x{quantity} in {settlementName}: " + detail,
                    sellName,
                    quantity,
                    sellPrice,
                    averagePrice,
                    sellMargin,
                    settlementName,
                    itemClassification,
                    profitType.ToString());
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
                return false;
            }

            if (isLadderWeapon)
            {
                var ladderTarget = NamedWeaponPriceLadder.ParseTargetFromTitle(item.Name?.ToString());
                var ladderTownGold = ReadTownGold(settlement);
                if (ladderTarget > 0 && ladderTarget > ladderTownGold)
                {
                    detail = "blocked: ladder target " + ladderTarget + " is above town gold " + ladderTownGold;
                    AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
                    return false;
                }
            }

            // Take the town's gold at face value: never sell more than the town can pay.
            var townGold = ReadTownGold(settlement);
            var affordable = sellPrice > 0 ? townGold / sellPrice : 0;
            if (affordable <= 0)
            {
                detail = "blocked: town gold " + townGold + " is below the red sell price " + sellPrice;
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
                return false;
            }

            if (quantity > affordable)
            {
                quantity = affordable;
                element = new ItemRosterElement(item, quantity);
            }

            var goldBefore = hero.Gold;
            var inventoryBefore = owned;
            AutomationRuntimeEventEmitter.Emit(
                AutomationRuntimeEventEmitter.TradeStarted,
                reason: "sell",
                payloadJson: "{\"itemId\":\"" + EscapeJson(item.StringId) + "\",\"quantity\":" + quantity +
                    ",\"nativeProfitType\":\"" + profitType + "\",\"averagePrice\":" + averagePrice +
                    ",\"sellPrice\":" + sellPrice + "}");

            if (TryInvokeSellItemsActionSell(mainParty.Party, settlement, item, quantity, out var methodUsed))
            {
                var goldAfter = hero.Gold;
                var inventoryAfter = GetItemCount(mainParty, item);
                var goldDelta = goldAfter - goldBefore;
                var soldDelta = inventoryBefore - inventoryAfter;

                result = new MapTradeExecutionResult
                {
                    GoldBefore = goldBefore,
                    GoldAfter = goldAfter,
                    GoldDelta = goldDelta,
                    ItemId = item.StringId,
                    ItemName = item.Name?.ToString() ?? item.StringId,
                    QuantityBought = soldDelta,
                    InventoryBefore = inventoryBefore,
                    InventoryAfter = inventoryAfter,
                    ExecutionMethod = methodUsed,
                    ItemClassification = string.IsNullOrWhiteSpace(itemClassification) ? "Ordinary" : itemClassification,
                    SettlementName = settlementName,
                    UnitPrice = sellPrice,
                    AveragePrice = averagePrice,
                    MarginPercent = sellMargin,
                    ProfitType = profitType.ToString()
                };

                if (soldDelta > 0 && goldDelta > 0)
                {
                    detail = $"sell verified via {methodUsed}: gold +{goldDelta}, items -{soldDelta}, nativeProfitType={profitType}, averagePrice={averagePrice}, sellPrice={sellPrice}";
                    RecordProvenTradeIteration(result, "sell");
                    return true;
                }

                detail = $"{methodUsed} invoked but delta not proven (gold {goldDelta}, items -{soldDelta})";
                AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
                return false;
            }

            detail = detail ?? "no applicable SellItemsAction Apply overload succeeded";
            AutomationRuntimeEventEmitter.Emit(AutomationRuntimeEventEmitter.TradeBlocked, reason: detail);
            return false;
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

        public static ItemObject ResolveItem(string itemId)
        {
            if (string.IsNullOrWhiteSpace(itemId))
            {
                return null;
            }

            try
            {
                return MBObjectManager.Instance?.GetObject<ItemObject>(itemId);
            }
            catch
            {
                return null;
            }
        }

        private static int GetItemCount(MobileParty party, ItemObject item)
        {
            try
            {
                return party?.ItemRoster?.GetItemNumber(item) ?? 0;
            }
            catch
            {
                return 0;
            }
        }

        private static bool TryInvokeBuyItemsAction(
            PartyBase buyerParty,
            Settlement settlement,
            ItemObject item,
            int quantity,
            out string methodUsed)
        {
            methodUsed = null;
            var type = ResolveType("TaleWorlds.CampaignSystem.Actions.BuyItemsAction");
            if (type == null)
            {
                return false;
            }

            var element = new ItemRosterElement(item, quantity);

            foreach (var method in type.GetMethods(BindingFlags.Public | BindingFlags.Static))
            {
                if (!string.Equals(method.Name, "Apply", StringComparison.Ordinal))
                {
                    continue;
                }

                var parameters = method.GetParameters();
                if (parameters.Length < 4)
                {
                    continue;
                }

                try
                {
                    var args = BuildApplyArguments(parameters, buyerParty, settlement.Party, settlement, element, quantity);
                    if (args == null)
                    {
                        continue;
                    }

                    method.Invoke(null, args);
                    methodUsed = $"BuyItemsAction.Apply({DescribeParameters(parameters)})";
                    return true;
                }
                catch
                {
                }
            }

            return false;
        }

        private static bool TryInvokeSellItemsActionSell(
            PartyBase sellerParty,
            Settlement settlement,
            ItemObject item,
            int quantity,
            out string methodUsed)
        {
            methodUsed = null;
            var type = ResolveType("TaleWorlds.CampaignSystem.Actions.SellItemsAction");
            if (type == null || settlement?.Party == null)
            {
                return false;
            }

            var element = new ItemRosterElement(item, quantity);
            var buyerParty = settlement.Party;

            foreach (var method in type.GetMethods(BindingFlags.Public | BindingFlags.Static))
            {
                if (!string.Equals(method.Name, "Apply", StringComparison.Ordinal))
                {
                    continue;
                }

                var parameters = method.GetParameters();
                if (parameters.Length < 4)
                {
                    continue;
                }

                try
                {
                    // SellItemsAction is seller-first: the main party sells, the settlement
                    // buys (its roster gains the item and it pays the hero the native sell price).
                    var args = BuildApplyArguments(parameters, sellerParty, buyerParty, settlement, element, quantity);
                    if (args == null)
                    {
                        continue;
                    }

                    method.Invoke(null, args);
                    methodUsed = $"SellItemsAction.Apply({DescribeParameters(parameters)}) party-sell";
                    return true;
                }
                catch
                {
                }
            }

            return false;
        }

        private static bool TryInvokeSellItemsActionBuy(
            PartyBase buyerParty,
            Settlement settlement,
            ItemObject item,
            int quantity,
            out string methodUsed)
        {
            methodUsed = null;
            var type = ResolveType("TaleWorlds.CampaignSystem.Actions.SellItemsAction");
            if (type == null || settlement?.Party == null)
            {
                return false;
            }

            var element = new ItemRosterElement(item, quantity);
            var sellerParty = settlement.Party;

            foreach (var method in type.GetMethods(BindingFlags.Public | BindingFlags.Static))
            {
                if (!string.Equals(method.Name, "Apply", StringComparison.Ordinal))
                {
                    continue;
                }

                var parameters = method.GetParameters();
                if (parameters.Length < 4)
                {
                    continue;
                }

                try
                {
                    // SellItemsAction is seller-first. For a settlement purchase the
                    // settlement sells and the main party buys; reversing these parties
                    // credits the hero and produces no inventory delta.
                    var args = BuildApplyArguments(parameters, sellerParty, buyerParty, settlement, element, quantity);
                    if (args == null)
                    {
                        continue;
                    }

                    method.Invoke(null, args);
                    methodUsed = $"SellItemsAction.Apply({DescribeParameters(parameters)}) settlement-buy";
                    return true;
                }
                catch
                {
                }
            }

            return false;
        }

        private static object[] BuildApplyArguments(
            ParameterInfo[] parameters,
            PartyBase primaryParty,
            PartyBase secondaryParty,
            Settlement settlement,
            ItemRosterElement element,
            int quantity)
        {
            var args = new object[parameters.Length];
            for (var i = 0; i < parameters.Length; i++)
            {
                var paramType = parameters[i].ParameterType;
                if (paramType == typeof(PartyBase))
                {
                    args[i] = i == 0 ? primaryParty : secondaryParty;
                }
                else if (paramType == typeof(ItemRosterElement))
                {
                    args[i] = element;
                }
                else if (paramType == typeof(int))
                {
                    args[i] = quantity;
                }
                else if (paramType == typeof(Settlement))
                {
                    args[i] = settlement;
                }
                else if (paramType.IsEnum)
                {
                    args[i] = Enum.GetValues(paramType).GetValue(0);
                }
                else if (parameters[i].HasDefaultValue)
                {
                    args[i] = parameters[i].DefaultValue;
                }
                else
                {
                    return null;
                }
            }

            return args;
        }

        private static string DescribeParameters(ParameterInfo[] parameters)
        {
            var sb = new StringBuilder();
            for (var i = 0; i < parameters.Length; i++)
            {
                if (i > 0)
                {
                    sb.Append(", ");
                }

                sb.Append(parameters[i].ParameterType.Name);
            }

            return sb.ToString();
        }

        private static Type ResolveType(string typeName)
        {
            return typeof(Campaign).Assembly.GetType(typeName)
                ?? AppDomain.CurrentDomain.GetAssemblies()
                    .SelectMany(a =>
                    {
                        try { return a.GetTypes(); }
                        catch { return Array.Empty<Type>(); }
                    })
                    .FirstOrDefault(t => t.FullName == typeName);
        }
    }
}
