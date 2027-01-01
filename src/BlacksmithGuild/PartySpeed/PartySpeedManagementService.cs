using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using BlacksmithGuild.DevTools;
using BlacksmithGuild.DevTools.Reporting;
using BlacksmithGuild.Food;
using BlacksmithGuild.HorseMarket;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Roster;
using TaleWorlds.Core;
using TaleWorlds.Library;

namespace BlacksmithGuild.PartySpeed
{
    /// <summary>
    /// Read-only party speed manager. It explains the native speed lines, separates
    /// herding waste from cargo waste, protects the food reserve and fastest mount
    /// reserve, and ranks town-trade-first disposal actions.
    /// </summary>
    public static class PartySpeedManagementService
    {
        public const string AnalyzePartySpeedCommand = "AnalyzePartySpeed";
        public const string ShowPartySpeedPlanCommand = "ShowPartySpeedPlan";
        public const string ReportFileName = "BlacksmithGuild_PartySpeedPlan.json";

        public static string ReportPath => Path.Combine(BasePath.Name, ReportFileName);
        public static string LastFailReason { get; private set; }
        public static PartySpeedPlanReport LastReport { get; private set; }

        public static bool RunAnalyzeNow(string source = AnalyzePartySpeedCommand)
        {
            LastFailReason = null;
            if (Campaign.Current == null || MobileParty.MainParty == null)
            {
                LastFailReason = "campaign not ready";
                DebugLogger.Test("[TBG PARTY SPEED] blocked: campaign not ready.", showInGame: false);
                return false;
            }

            try
            {
                var report = BuildReport(source);
                LastReport = report;
                WriteReport(report);
                InGameNotice.Info(ModDisplay.CompactLine(
                    "PartySpeed",
                    $"speed={report.CurrentSpeed:0.##} animals={report.CurrentAnimals}->{report.PlannedAnimals} surplusWeight={report.SurplusWeight:0.#} actions={report.Actions.Count}"));
                DebugLogger.Test(
                    $"[TBG PARTY SPEED] verdict={report.Verdict} speed={report.CurrentSpeed:0.##} herding={report.HerdingPenaltyNow:0.##} cargo={report.CargoPenaltyNow:0.##} next={report.NextAction}",
                    showInGame: false);
                return true;
            }
            catch (Exception ex)
            {
                LastFailReason = ex.Message;
                DebugLogger.Test("[TBG PARTY SPEED] AnalyzePartySpeed failed: " + ex.Message, showInGame: false);
                return false;
            }
        }

        public static bool ShowLast()
        {
            if (LastReport == null)
            {
                return RunAnalyzeNow(ShowPartySpeedPlanCommand);
            }

            WriteReport(LastReport);
            InGameNotice.Info(ModDisplay.CompactLine(
                "PartySpeed",
                $"speed={LastReport.CurrentSpeed:0.##} planSpeed={LastReport.EstimatedSpeedAfterPlan:0.##} actions={LastReport.Actions.Count}"));
            return true;
        }

        public static PartySpeedPlanReport BuildReport(string source)
        {
            var party = MobileParty.MainParty;
            var menu = MemberCounts.Read(party);
            var food = FoodInventoryAnalyzer.Analyze(party);
            var speedLines = ReadSpeedLines(party);
            var report = new PartySpeedPlanReport
            {
                GeneratedUtc = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture),
                Source = source ?? AnalyzePartySpeedCommand,
                Report = "party_speed_plan",
                Verdict = "speed_plan_ready",
                PolicyMode = "speed_first_food_only_no_profit_trade",
                ReadOnly = true,
                MutationAuthorized = false,
                ProfitTradingDeprioritized = true,
                Food = food,
                MemberCount = menu.TotalMen,
                HealthyCount = menu.HealthyMen,
                WoundedCount = menu.WoundedMen,
                MountedMen = menu.MountedHealthy,
                Footmen = menu.FootMen,
                PrisonerCount = SafePrisonerCount(party),
                SpeedLines = speedLines,
                CurrentSpeed = SafeFloat(() => party.Speed),
                BaseSpeed = ResolveBaseSpeed(speedLines, SafeFloat(() => party.LastCalculatedBaseSpeed)),
                Morale = SafeFloat(() => party.Morale),
                Capacity = SafeFloat(() => party.InventoryCapacity),
                TotalWeight = SafeFloat(() => party.TotalWeightCarried),
                CurrentSettlement = ResolveSettlementName(party),
                TownTradeAvailable = IsTownTradeAvailable(party, out var tradeReason),
                TownTradeReason = tradeReason,
                Limitations = "Read-only plan. It does not sell, discard, buy, or move items. Sell surplus at a settlement Trade menu first. Discard only named unbuyable stacks when no town trade is reachable or the merchant cannot buy the remainder. Keep the protected food and mount lists before confirming Done."
            };

            report.TargetFoodItems = Math.Max(
                FoodProtectionPolicy.MinimumFoodItemFloor,
                (int)Math.Ceiling(food.EstimatedDailyFoodDemand * FoodDemandPolicy.TargetFoodBufferDays));
            report.TargetFoodTypes = FoodProtectionPolicy.MinimumFoodDiversityFloor;
            var rows = BuildRows(party, food, menu, report);
            report.CurrentAnimals = rows.Where(r => r.IsAnimal).Sum(r => r.Amount);
            report.PlannedAnimals = rows.Where(r => r.IsAnimal).Sum(r => r.KeepQuantity);
            report.CurrentAnimalWeight = rows.Where(r => r.IsAnimal).Sum(r => r.TotalWeight);
            report.CurrentHerdingExcess = Math.Max(0, report.CurrentAnimals - report.MemberCount);
            report.TargetAnimals = report.MemberCount;
            report.FoodReserveItems = rows.Where(r => r.IsFood && !r.IsQuestItem).Sum(r => r.KeepQuantity);
            report.FoodReserveTypes = rows
                .Where(r => r.IsFood && !r.IsQuestItem && r.KeepQuantity > 0)
                .Select(r => r.StringId)
                .Distinct(StringComparer.OrdinalIgnoreCase)
                .Count();

            ResolvePlan(rows, report);
            ResolveSpeedFactors(speedLines, report);
            ResolveScenarios(rows, report);
            BuildActions(rows, report);
            report.DisposalItems = rows
                .Where(r => r.SurplusQuantity > 0)
                .OrderByDescending(r => r.Priority)
                .ThenByDescending(r => r.SurplusWeight)
                .ThenBy(r => r.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();
            report.KeepItems = rows
                .Where(r => r.KeepQuantity > 0)
                .OrderByDescending(r => r.IsAnimal)
                .ThenByDescending(r => r.IsFood)
                .ThenBy(r => r.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();

            report.NextAction = report.Actions.Count > 0
                ? report.Actions[0].Instruction
                : "No herding or surplus cargo action needed. Keep the food reserve and fastest mount reserve.";
            return report;
        }

        private static List<PartySpeedItemRow> BuildRows(
            MobileParty party,
            FoodInventoryStatus food,
            MemberCounts menu,
            PartySpeedPlanReport report)
        {
            var rows = new List<PartySpeedItemRow>();
            var roster = party?.ItemRoster;
            if (roster == null)
            {
                return rows;
            }

            for (var i = 0; i < roster.Count; i++)
            {
                ItemRosterElement element;
                try
                {
                    element = roster.GetElementCopyAtIndex(i);
                }
                catch
                {
                    continue;
                }

                var item = element.EquipmentElement.Item;
                if (item == null || element.Amount <= 0)
                {
                    continue;
                }

                var isFood = FoodProtectionPolicy.IsFoodItem(item);
                var isAnimal = HorseMarketClassifier.IsHorseOrAnimalCandidate(item);
                var isQuest = SafeBool(() => element.EquipmentElement.IsQuestItem);
                var isTradeGood = SafeBool(() => item.IsTradeGood)
                    || SafeBool(() => item.ItemCategory != null && item.ItemCategory.IsTradeGood);
                var classification = isAnimal
                    ? HorseMarketClassifier.Classify(item)
                    : null;
                var itemType = SafeItemType(item);
                var category = ClassifyCategory(isFood, isAnimal, isQuest, isTradeGood, itemType, classification);
                var unitWeight = Math.Max(0f, SafeFloat(() => item.Weight));
                var amount = element.Amount;
                var row = new PartySpeedItemRow
                {
                    StringId = item.StringId ?? item.Name?.ToString() ?? "unknown",
                    Name = item.Name?.ToString() ?? item.StringId ?? "unknown",
                    Category = category,
                    ItemType = itemType,
                    Amount = amount,
                    UnitWeight = unitWeight,
                    TotalWeight = unitWeight * amount,
                    UnitValue = SafeInt(() => item.Value),
                    TotalValue = SafeInt(() => item.Value) * amount,
                    IsFood = isFood,
                    IsAnimal = isAnimal,
                    IsQuestItem = isQuest,
                    IsTradeGood = isTradeGood,
                    IsMountable = SafeBool(() => item.IsMountable),
                    IsUniqueItem = SafeBool(() => item.IsUniqueItem),
                    NotMerchandise = SafeBool(() => item.NotMerchandise),
                    AnimalClassification = classification?.Classification.ToString() ?? string.Empty,
                    HorseSpeed = isAnimal ? SafeNullableFloat(() => item.HorseComponent?.Speed) : null,
                    HorseTier = isAnimal ? SafeInt(() => (int)item.Tier) : 0,
                    CapacityContribution = isAnimal && classification != null
                        ? HorseMarketClassifier.EstimateCapacityContribution(item, classification.Classification)
                        : 0f,
                    KeepQuantity = 0,
                    SurplusQuantity = 0,
                    Priority = 0,
                    ProtectionReason = string.Empty,
                    Disposition = "keep"
                };
                rows.Add(row);
            }

            // 1. Food reserve: keep the 7-day target and at least 3 unique food types.
            AssignFoodReserve(rows, report.TargetFoodItems, report.TargetFoodTypes);

            // 2. Fast mount reserve for Footmen on horses: keep the fastest mountable
            // animals up to the healthy footman count, never adding troops.
            AssignFastMountReserve(rows, menu.FootMen);

            // 3. Quest, unique, and non-merchandise items are protected.
            foreach (var row in rows)
            {
                if (row.IsQuestItem)
                {
                    row.KeepQuantity = row.Amount;
                    row.ProtectionReason = "quest_item";
                    row.Disposition = "keep_protected";
                    row.Priority = 0;
                }
                else if (row.IsUniqueItem || row.NotMerchandise)
                {
                    row.KeepQuantity = row.Amount;
                    row.ProtectionReason = "unique_or_not_merchandise";
                    row.Disposition = "keep_protected";
                    row.Priority = 0;
                }
            }

            // Start all non-protected non-reserved quantity as surplus.
            foreach (var row in rows)
            {
                if (row.KeepQuantity > row.Amount)
                {
                    row.KeepQuantity = row.Amount;
                }

                row.SurplusQuantity = Math.Max(0, row.Amount - row.KeepQuantity);
                if (row.SurplusQuantity <= 0)
                {
                    row.Priority = 0;
                    continue;
                }

                if (row.IsQuestItem || row.IsUniqueItem || row.NotMerchandise)
                {
                    row.SurplusQuantity = 0;
                    row.Priority = 0;
                    continue;
                }

                AssignPriority(row);
                row.Disposition = "sell_at_town_trade_first";
            }

            return rows;
        }

        private static void AssignFoodReserve(List<PartySpeedItemRow> rows, int targetFoodItems, int targetFoodTypes)
        {
            var foodRows = rows
                .Where(r => r.IsFood && !r.IsQuestItem && !r.IsUniqueItem && !r.NotMerchandise)
                .OrderByDescending(r => r.UnitValue)
                .ThenBy(r => r.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();
            var remainingItems = Math.Max(0, targetFoodItems);
            var protectedTypes = 0;

            foreach (var row in foodRows)
            {
                if (protectedTypes >= targetFoodTypes)
                {
                    break;
                }

                row.KeepQuantity = 1;
                row.ProtectionReason = "food_diversity_floor";
                remainingItems = Math.Max(0, remainingItems - 1);
                protectedTypes++;
            }

            foreach (var row in foodRows)
            {
                var available = Math.Max(0, row.Amount - row.KeepQuantity);
                if (remainingItems <= 0 || available <= 0)
                {
                    continue;
                }

                var add = Math.Min(available, remainingItems);
                row.KeepQuantity += add;
                remainingItems -= add;
                if (string.IsNullOrEmpty(row.ProtectionReason))
                {
                    row.ProtectionReason = "food_reserve_7_days";
                }
            }

            foreach (var row in foodRows)
            {
                if (row.KeepQuantity > 0 && string.IsNullOrEmpty(row.ProtectionReason))
                {
                    row.ProtectionReason = "food_reserve";
                }
            }
        }

        private static void AssignFastMountReserve(List<PartySpeedItemRow> rows, int footmen)
        {
            var reserveNeeded = Math.Max(0, footmen);
            if (reserveNeeded <= 0)
            {
                return;
            }

            var mountRows = rows
                .Where(r => r.IsAnimal && r.IsMountable && !r.IsQuestItem && !r.IsUniqueItem && !r.NotMerchandise)
                .OrderByDescending(r => r.HorseSpeed ?? 0f)
                .ThenByDescending(r => r.HorseTier)
                .ThenByDescending(r => r.UnitValue)
                .ThenBy(r => r.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();

            foreach (var row in mountRows)
            {
                if (reserveNeeded <= 0)
                {
                    break;
                }

                var keep = Math.Min(row.Amount, reserveNeeded);
                row.KeepQuantity = Math.Max(row.KeepQuantity, keep);
                row.ProtectionReason = "fastest_mount_reserve_for_footmen";
                reserveNeeded -= keep;
            }
        }

        private static void ResolvePlan(List<PartySpeedItemRow> rows, PartySpeedPlanReport report)
        {
            var totalWeight = report.TotalWeight > 0f
                ? report.TotalWeight
                : rows.Sum(r => r.TotalWeight);
            report.TotalWeight = totalWeight;
            report.PlanWeightBeforeCapacityRestore = rows.Sum(r => (r.KeepQuantity * r.UnitWeight));
            report.SurplusWeight = rows.Sum(r => r.SurplusQuantity * r.UnitWeight);
            report.SurplusBaseValue = rows.Sum(r => (long)r.SurplusQuantity * r.UnitValue);

            // If removing animals would drop carrying capacity below the remaining
            // load, keep just enough extra animals (within herd headroom) to avoid
            // making the party overburdened.
            var keepAnimals = rows.Where(r => r.IsAnimal).Sum(r => r.KeepQuantity);
            var plannedCapacity = report.Capacity;
            foreach (var row in rows.Where(r => r.IsAnimal))
            {
                if (row.SurplusQuantity > 0)
                {
                    plannedCapacity -= row.CapacityContribution * row.SurplusQuantity;
                }
            }

            plannedCapacity = Math.Max(0f, plannedCapacity);
            var plannedWeight = rows.Sum(r => r.KeepQuantity * r.UnitWeight);
            var headroom = Math.Max(0, report.MemberCount - keepAnimals);
            var capacityRestoreCandidates = rows
                .Where(r => r.IsAnimal && r.SurplusQuantity > 0)
                .OrderByDescending(r => r.CapacityContribution)
                .ThenByDescending(r => r.AnimalClassification == HorseAnimalClassification.PackAnimal.ToString())
                .ToList();

            foreach (var row in capacityRestoreCandidates)
            {
                while (headroom > 0
                       && row.SurplusQuantity > 0
                       && plannedWeight > plannedCapacity
                       && row.CapacityContribution > row.UnitWeight)
                {
                    row.KeepQuantity++;
                    row.SurplusQuantity--;
                    keepAnimals++;
                    headroom--;
                    plannedWeight += row.UnitWeight;
                    plannedCapacity += row.CapacityContribution;
                    row.ProtectionReason = "capacity_reserve_within_herd_headroom";
                    if (row.SurplusQuantity <= 0)
                    {
                        row.Disposition = "keep";
                        row.Priority = 0;
                    }
                }
            }

            report.PlannedAnimals = keepAnimals;
            report.PlannedHerdingExcess = Math.Max(0, report.PlannedAnimals - report.MemberCount);
            report.PlannedWeight = rows.Sum(r => r.KeepQuantity * r.UnitWeight);
            report.PlannedCapacity = Math.Max(0f, plannedCapacity);
            report.PlannedFreeCapacity = Math.Max(0f, report.PlannedCapacity - report.PlannedWeight);
            report.PlannedBufferPercent = report.PlannedCapacity > 0f
                ? report.PlannedFreeCapacity / report.PlannedCapacity * 100f
                : 0f;
            report.PlannedHerdingPenalty = CalculateHerdingPenalty(report.PlannedHerdingExcess, report.MemberCount);

            // Recompute surplus after capacity reserve restoration.
            foreach (var row in rows)
            {
                row.SurplusQuantity = Math.Max(0, row.Amount - row.KeepQuantity);
                row.SurplusWeight = row.SurplusQuantity * row.UnitWeight;
                row.SurplusBaseValue = (long)row.SurplusQuantity * row.UnitValue;
                if (row.SurplusQuantity <= 0)
                {
                    row.Disposition = row.KeepQuantity > 0 ? "keep" : "keep_protected";
                    row.Priority = 0;
                }
                else
                {
                    row.Disposition = "sell_at_town_trade_first";
                }
            }

            report.SurplusWeight = rows.Sum(r => r.SurplusWeight);
            report.SurplusBaseValue = rows.Sum(r => r.SurplusBaseValue);
            report.SurplusAnimalCount = rows.Where(r => r.IsAnimal).Sum(r => r.SurplusQuantity);
            report.SurplusCargoWeight = rows.Where(r => !r.IsAnimal).Sum(r => r.SurplusWeight);
            report.PlannedAnimals = rows.Where(r => r.IsAnimal).Sum(r => r.KeepQuantity);
            report.PlannedHerdingExcess = Math.Max(0, report.PlannedAnimals - report.MemberCount);
            report.PlannedHerdingPenalty = CalculateHerdingPenalty(report.PlannedHerdingExcess, report.MemberCount);
        }

        private static void ResolveSpeedFactors(List<PartySpeedSpeedLine> lines, PartySpeedPlanReport report)
        {
            report.HerdingPenaltyNow = SumMatching(lines, "herding", "herd");
            report.CargoPenaltyNow = SumMatching(lines, "cargo", "overburden");
            report.WoundedPenaltyNow = SumMatching(lines, "wound");
            report.PrisonerPenaltyNow = SumMatching(lines, "prisoner");
            report.MoraleLine = SumMatching(lines, "morale");
            report.OtherPenaltyLines = lines
                .Where(l => l.Value < -0.0001f
                    && !Matches(l.Label, "herding", "herd", "cargo", "overburden", "wound", "prisoner", "morale"))
                .ToList();

            // Native speed lines are authoritative when present. If the line is
            // absent, fall back to the documented herding formula.
            if (Math.Abs(report.HerdingPenaltyNow) < 0.0001f && report.CurrentHerdingExcess > 0)
            {
                report.HerdingPenaltyNow = -CalculateHerdingPenalty(report.CurrentHerdingExcess, report.MemberCount);
            }

            report.HerdingRecoveryEstimate = EstimateHerdingRecovery(report);
            report.CargoRecoveryEstimate = EstimateCargoRecovery(report);
            report.EstimatedSpeedAfterPlan = Math.Max(
                0.1f,
                report.CurrentSpeed + report.HerdingRecoveryEstimate + report.CargoRecoveryEstimate);
            report.EstimatedSpeedGain = report.EstimatedSpeedAfterPlan - report.CurrentSpeed;
            report.EstimateConfidence = lines.Count > 0 ? "native_speed_lines" : "formula_fallback";
        }

        private static void ResolveScenarios(List<PartySpeedItemRow> rows, PartySpeedPlanReport report)
        {
            var herdOnlyWeight = report.TotalWeight - report.SurplusAnimalWeightEstimate(rows);
            var herdOnlyRecovery = EstimateHerdingRecovery(report);
            report.Scenarios.Add(new PartySpeedScenario
            {
                Name = "current",
                Description = "Current party state from native SpeedExplained.",
                CurrentSpeed = report.CurrentSpeed,
                EstimatedSpeed = report.CurrentSpeed,
                EstimatedGain = 0f,
                Animals = report.CurrentAnimals,
                Weight = report.TotalWeight,
                SurplusWeightToRemove = 0f
            });
            report.Scenarios.Add(new PartySpeedScenario
            {
                Name = "herd_only",
                Description = "Remove excess animals down to at most party men; keep fastest mount reserve.",
                CurrentSpeed = report.CurrentSpeed,
                EstimatedSpeed = Math.Max(0.1f, report.CurrentSpeed + herdOnlyRecovery),
                EstimatedGain = herdOnlyRecovery,
                Animals = Math.Max(report.MemberCount, report.PlannedAnimals),
                Weight = Math.Max(0f, herdOnlyWeight),
                SurplusWeightToRemove = rows.Where(r => r.IsAnimal).Sum(r => r.SurplusWeight)
            });
            report.Scenarios.Add(new PartySpeedScenario
            {
                Name = "cargo_only",
                Description = "Sell or discard surplus non-animal cargo; keep food reserve and protected items.",
                CurrentSpeed = report.CurrentSpeed,
                EstimatedSpeed = Math.Max(0.1f, report.CurrentSpeed + EstimateCargoRecovery(report)),
                EstimatedGain = EstimateCargoRecovery(report),
                Animals = report.CurrentAnimals,
                Weight = Math.Max(0f, report.TotalWeight - report.SurplusCargoWeight),
                SurplusWeightToRemove = report.SurplusCargoWeight
            });
            report.Scenarios.Add(new PartySpeedScenario
            {
                Name = "combined_plan",
                Description = "Apply both animal and cargo actions in the prioritized action list.",
                CurrentSpeed = report.CurrentSpeed,
                EstimatedSpeed = report.EstimatedSpeedAfterPlan,
                EstimatedGain = report.EstimatedSpeedGain,
                Animals = report.PlannedAnimals,
                Weight = report.PlannedWeight,
                SurplusWeightToRemove = report.SurplusWeight
            });
        }

        private static void BuildActions(List<PartySpeedItemRow> rows, PartySpeedPlanReport report)
        {
            var actions = new List<PartySpeedAction>();

            if (!string.Equals(report.Food.QuantityStatus, "ok", StringComparison.OrdinalIgnoreCase)
                || !string.Equals(report.Food.DiversityStatus, "ok", StringComparison.OrdinalIgnoreCase)
                || string.Equals(report.Food.ForecastStatus, "critical", StringComparison.OrdinalIgnoreCase)
                || string.Equals(report.Food.ForecastStatus, "low", StringComparison.OrdinalIgnoreCase))
            {
                actions.Add(new PartySpeedAction
                {
                    Priority = 100,
                    ActionType = "protect_food_runway",
                    Title = "Keep food safe before shedding cargo",
                    Instruction = "Buy food in a town before selling surplus. Keep at least " + report.TargetFoodItems + " food items and " + report.TargetFoodTypes + " food types protected. Run .\\Run-FoodAdvisory.cmd for the market plan.",
                    Reason = report.Food.Detail,
                    TownTradeFirst = false,
                    DiscardFallbackOnly = false
                });
            }

            if (report.SurplusAnimalCount > 0 || report.CurrentHerdingExcess > 0)
            {
                var fastestKeep = rows
                    .Where(r => r.IsAnimal && r.IsMountable && r.KeepQuantity > 0)
                    .OrderByDescending(r => r.HorseSpeed ?? 0f)
                    .ThenByDescending(r => r.HorseTier)
                    .Take(5)
                    .Select(r => r.Name + " x" + r.KeepQuantity)
                    .ToList();
                actions.Add(new PartySpeedAction
                {
                    Priority = 90,
                    ActionType = "reduce_herding_and_excess_animals",
                    Title = "Reduce animals to the herd target",
                    Instruction = report.TownTradeAvailable
                        ? $"Open the settlement Trade menu first and sell {report.SurplusAnimalCount} surplus animals. Keep the herd at or below {report.MemberCount} animals. Discard only named stacks the merchant cannot buy."
                        : $"Travel to a town and open Trade first to sell {report.SurplusAnimalCount} surplus animals. If no town trade is reachable, discard only named unwanted animal stacks needed to reach at most {report.MemberCount} animals. Never use the discard-panel Take All double-arrow.",
                    Reason = $"animals={report.CurrentAnimals} men={report.MemberCount} excess={report.CurrentHerdingExcess} plannedAnimals={report.PlannedAnimals} herdingPenalty={report.HerdingPenaltyNow:0.##} protection={string.Join(", ", fastestKeep)}",
                    TownTradeFirst = true,
                    DiscardFallbackOnly = true,
                    TargetAnimals = report.MemberCount,
                    CurrentAnimals = report.CurrentAnimals,
                    SurplusAnimals = report.SurplusAnimalCount,
                    EstimatedSpeedGain = report.HerdingRecoveryEstimate
                });
            }

            if (report.SurplusCargoWeight > 0.0001f || report.PlannedWeight > report.PlannedCapacity + 0.0001f)
            {
                actions.Add(new PartySpeedAction
                {
                    Priority = 85,
                    ActionType = "sell_surplus_cargo_town_first",
                    Title = "Sell surplus goods and gear for speed",
                    Instruction = report.TownTradeAvailable
                        ? $"Open the settlement Trade menu first and sell {report.DisposalItems.Count} surplus item rows ({report.SurplusWeight:0.#} weight). Keep the protected food and mount rows. Do not run profit trade routes; this is disposal only."
                        : $"Travel to a town and open Trade first to sell {report.DisposalItems.Count} surplus item rows ({report.SurplusWeight:0.#} weight). If trade is unreachable or merchant gold runs out, discard only the named unbuyable stacks needed to restore party function.",
                    Reason = $"currentWeight={report.TotalWeight:0.#} projectedWeight={report.PlannedWeight:0.#} capacity={report.PlannedCapacity:0.#} cargoPenalty={report.CargoPenaltyNow:0.##} projectedBuffer={report.PlannedBufferPercent:0.#}%",
                    TownTradeFirst = true,
                    DiscardFallbackOnly = true,
                    EstimatedSpeedGain = report.CargoRecoveryEstimate
                });
            }

            if (report.WoundedCount > 0 && Math.Abs(report.WoundedPenaltyNow) > 0.0001f)
            {
                actions.Add(new PartySpeedAction
                {
                    Priority = 55,
                    ActionType = "heal_wounded",
                    Title = "Heal wounded troops",
                    Instruction = "Let wounded troops recover in a town or keep a surgeon assigned; the native wounded speed line is active.",
                    Reason = $"wounded={report.WoundedCount} nativeWoundedPenalty={report.WoundedPenaltyNow:0.##}",
                    TownTradeFirst = false,
                    DiscardFallbackOnly = false
                });
            }

            if (report.PrisonerCount > 0 && Math.Abs(report.PrisonerPenaltyNow) > 0.0001f)
            {
                actions.Add(new PartySpeedAction
                {
                    Priority = 50,
                    ActionType = "reduce_prisoners",
                    Title = "Reduce prisoner speed penalty",
                    Instruction = "Sell or ransom prisoners at a town or release prisoners you do not need; the native prisoner speed line is active.",
                    Reason = $"prisoners={report.PrisonerCount} nativePrisonerPenalty={report.PrisonerPenaltyNow:0.##}",
                    TownTradeFirst = false,
                    DiscardFallbackOnly = false
                });
            }

            if (report.Footmen > 0 && report.PlannedAnimals < report.MemberCount)
            {
                var keptMounts = rows.Where(r => r.IsAnimal && r.IsMountable).Sum(r => r.KeepQuantity);
                if (keptMounts < report.Footmen)
                {
                    var headroom = report.MemberCount - report.PlannedAnimals;
                    var missing = Math.Min(headroom, report.Footmen - keptMounts);
                    if (missing > 0)
                    {
                        actions.Add(new PartySpeedAction
                        {
                            Priority = 30,
                            ActionType = "consider_fast_mount_reserve",
                            Title = "Consider fast mounts for footmen after cleaning the herd",
                            Instruction = $"After selling the excess herd, there is room for up to {missing} fast mounts for footmen. Buy only fast mounts if you need the Footmen on horses bonus; do not add troops to dilute herding.",
                            Reason = $"footmen={report.Footmen} keptMounts={keptMounts} herdHeadroom={headroom}",
                            TownTradeFirst = false,
                            DiscardFallbackOnly = false
                        });
                    }
                }
            }

            if (report.OtherPenaltyLines.Count > 0)
            {
                var lines = report.OtherPenaltyLines
                    .OrderBy(l => l.Value)
                    .Take(4)
                    .Select(l => l.Label + "=" + l.Value.ToString("0.##", CultureInfo.InvariantCulture));
                actions.Add(new PartySpeedAction
                {
                    Priority = 20,
                    ActionType = "review_other_native_speed_lines",
                    Title = "Review other native speed factors",
                    Instruction = "Check the speed tooltip lines below for wounded, morale, terrain, weather, night, or disorganized effects. The main plan handles herding and cargo.",
                    Reason = string.Join("; ", lines),
                    TownTradeFirst = false,
                    DiscardFallbackOnly = false
                });
            }

            report.Actions = actions.OrderByDescending(a => a.Priority).ToList();
        }

        private static float EstimateHerdingRecovery(PartySpeedPlanReport report)
        {
            var currentExcess = Math.Max(0, report.CurrentHerdingExcess);
            var plannedExcess = Math.Max(0, report.PlannedHerdingExcess);
            if (currentExcess <= 0 || plannedExcess >= currentExcess)
            {
                return 0f;
            }

            var removedFraction = (float)(currentExcess - plannedExcess) / currentExcess;
            var penaltyMagnitude = Math.Abs(report.HerdingPenaltyNow);
            if (penaltyMagnitude < 0.0001f)
            {
                penaltyMagnitude = CalculateHerdingPenalty(currentExcess, report.MemberCount);
            }

            return penaltyMagnitude * Math.Max(0f, Math.Min(1f, removedFraction));
        }

        private static float EstimateCargoRecovery(PartySpeedPlanReport report)
        {
            if (report.TotalWeight <= 0.0001f || report.SurplusWeight <= 0.0001f)
            {
                return 0f;
            }

            var cargoMagnitude = Math.Abs(report.CargoPenaltyNow);
            if (cargoMagnitude < 0.0001f)
            {
                return 0f;
            }

            var removedFraction = Math.Max(0f, Math.Min(1f, report.SurplusWeight / report.TotalWeight));
            return cargoMagnitude * removedFraction;
        }

        private static float CalculateHerdingPenalty(int animals, int men)
        {
            if (animals <= men || men <= 0)
            {
                return 0f;
            }

            var excess = animals - men;
            return Math.Min(0.8f, 0.3f * excess / men);
        }

        private static List<PartySpeedSpeedLine> ReadSpeedLines(MobileParty party)
        {
            var result = new List<PartySpeedSpeedLine>();
            if (party == null)
            {
                return result;
            }

            try
            {
                var lines = party.SpeedExplained.GetLines();
                if (lines == null)
                {
                    return result;
                }

                foreach (var line in lines)
                {
                    var label = string.IsNullOrWhiteSpace(line.Item1) ? "speed" : line.Item1;
                    result.Add(new PartySpeedSpeedLine
                    {
                        Label = label,
                        Value = line.Item2
                    });
                }
            }
            catch
            {
                // Leave the list empty; formulas and native Speed still work.
            }

            return result;
        }

        private static float ResolveBaseSpeed(List<PartySpeedSpeedLine> lines, float fallback)
        {
            if (fallback > 0f)
            {
                return fallback;
            }

            var baseLine = lines.FirstOrDefault(l => Matches(l.Label, "base"));
            return baseLine != null ? baseLine.Value : 0f;
        }

        private static float SumMatching(List<PartySpeedSpeedLine> lines, params string[] keywords)
        {
            if (lines == null || lines.Count == 0)
            {
                return 0f;
            }

            return lines.Where(l => Matches(l.Label, keywords)).Sum(l => l.Value);
        }

        private static bool Matches(string label, params string[] keywords)
        {
            if (string.IsNullOrWhiteSpace(label))
            {
                return false;
            }

            foreach (var keyword in keywords)
            {
                if (label.IndexOf(keyword, StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    return true;
                }
            }

            return false;
        }

        private static string ClassifyCategory(
            bool isFood,
            bool isAnimal,
            bool isQuest,
            bool isTradeGood,
            string itemType,
            HorseMarketClassifier.ClassificationResult classification)
        {
            if (isQuest) return "Quest";
            if (isFood) return "Food";
            if (isAnimal)
            {
                return classification != null
                    ? "Animal:" + classification.Classification
                    : "Animal";
            }

            if (isTradeGood || string.Equals(itemType, "Goods", StringComparison.OrdinalIgnoreCase))
            {
                return "TradeGood";
            }

            if (string.Equals(itemType, "HorseHarness", StringComparison.OrdinalIgnoreCase))
            {
                return "HorseHarness";
            }

            if (string.Equals(itemType, "OneHandedWeapon", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "TwoHandedWeapon", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "Polearm", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "Bow", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "Crossbow", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "Thrown", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "Arrows", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "Bolts", StringComparison.OrdinalIgnoreCase)
                || string.Equals(itemType, "Shield", StringComparison.OrdinalIgnoreCase))
            {
                return "Weapon";
            }

            if (itemType.IndexOf("Armor", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                return "Armor";
            }

            if (string.Equals(itemType, "Animal", StringComparison.OrdinalIgnoreCase))
            {
                return "Animal";
            }

            return "Cargo";
        }

        private static void AssignPriority(PartySpeedItemRow row)
        {
            if (row.IsAnimal)
            {
                var cls = row.AnimalClassification;
                if (string.Equals(cls, HorseAnimalClassification.Livestock.ToString(), StringComparison.OrdinalIgnoreCase))
                    row.Priority = 100;
                else if (string.Equals(cls, HorseAnimalClassification.UnknownHorse.ToString(), StringComparison.OrdinalIgnoreCase))
                    row.Priority = 95;
                else if (string.Equals(cls, HorseAnimalClassification.PackAnimal.ToString(), StringComparison.OrdinalIgnoreCase))
                    row.Priority = 80;
                else if (string.Equals(cls, HorseAnimalClassification.RidingMount.ToString(), StringComparison.OrdinalIgnoreCase))
                    row.Priority = 60;
                else if (string.Equals(cls, HorseAnimalClassification.WarMount.ToString(), StringComparison.OrdinalIgnoreCase))
                    row.Priority = 45;
                else if (string.Equals(cls, HorseAnimalClassification.NobleMount.ToString(), StringComparison.OrdinalIgnoreCase))
                    row.Priority = 40;
                else
                    row.Priority = 70;

                // Among surplus animals, favor keeping slower/less useful ones only if no herd pressure.
                row.Priority += (int)Math.Max(0f, 25f - (row.HorseSpeed ?? 0f));
                return;
            }

            if (row.IsFood)
            {
                row.Priority = 30;
            }
            else if (row.IsTradeGood || row.Category == "TradeGood")
            {
                row.Priority = 90;
            }
            else if (row.Category == "Weapon" || row.Category == "Armor" || row.Category == "HorseHarness")
            {
                row.Priority = 70;
            }
            else
            {
                row.Priority = 55;
            }

            row.Priority += (int)Math.Min(20f, row.UnitWeight);
        }

        private static bool IsTownTradeAvailable(MobileParty party, out string reason)
        {
            try
            {
                var settlement = party?.CurrentSettlement;
                if (settlement == null)
                {
                    reason = "party is not at a settlement; travel to a town and open Trade first";
                    return false;
                }

                if (settlement.ItemRoster == null)
                {
                    reason = "current settlement has no market roster";
                    return false;
                }

                if (settlement.IsTown || settlement.IsVillage || settlement.IsCastle)
                {
                    reason = "settlement market is available; open Trade first";
                    return true;
                }

                reason = "current settlement has no trade market";
                return false;
            }
            catch
            {
                reason = "settlement trade availability could not be read";
                return false;
            }
        }

        private static string ResolveSettlementName(MobileParty party)
        {
            try
            {
                var settlement = party?.CurrentSettlement;
                return settlement?.Name?.ToString() ?? settlement?.StringId ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        private static int SafePrisonerCount(MobileParty party)
        {
            try
            {
                return party?.PrisonRoster?.TotalManCount ?? 0;
            }
            catch
            {
                return 0;
            }
        }

        private static string SafeItemType(ItemObject item)
        {
            try
            {
                return item?.ItemType.ToString() ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
        }

        private static bool SafeBool(Func<bool> read)
        {
            try { return read(); } catch { return false; }
        }

        private static int SafeInt(Func<int> read)
        {
            try { return read(); } catch { return 0; }
        }

        private static float SafeFloat(Func<float> read)
        {
            try { return read(); } catch { return 0f; }
        }

        private static float? SafeNullableFloat(Func<float?> read)
        {
            try { return read(); } catch { return null; }
        }

        private sealed class MemberCounts
        {
            public int TotalMen;
            public int HealthyMen;
            public int WoundedMen;
            public int MountedHealthy;
            public int FootMen;

            public static MemberCounts Read(MobileParty party)
            {
                var counts = new MemberCounts();
                try
                {
                    var roster = party?.MemberRoster;
                    if (roster == null)
                    {
                        return counts;
                    }

                    counts.TotalMen = roster.TotalManCount;
                    counts.HealthyMen = roster.TotalHealthyCount;
                    counts.WoundedMen = roster.TotalWounded;
                    foreach (var element in roster.GetTroopRoster())
                    {
                        var character = element.Character;
                        if (character == null)
                        {
                            continue;
                        }

                        var healthy = Math.Max(0, element.Number - element.WoundedNumber);
                        if (character.IsMounted)
                        {
                            counts.MountedHealthy += healthy;
                        }
                        else
                        {
                            counts.FootMen += healthy;
                        }
                    }
                }
                catch
                {
                    // Keep safe defaults.
                }

                return counts;
            }
        }

        private static void WriteReport(PartySpeedPlanReport report)
        {
            if (report == null)
            {
                return;
            }

            var sb = new StringBuilder();
            sb.AppendLine("{");
            JsonStr(sb, "generatedUtc", report.GeneratedUtc, true);
            JsonStr(sb, "source", report.Source, true);
            JsonStr(sb, "report", report.Report, true);
            JsonStr(sb, "verdict", report.Verdict, true);
            JsonStr(sb, "nextAction", report.NextAction, true);
            JsonStr(sb, "policyMode", report.PolicyMode, true);
            sb.AppendLine("  \"readOnly\": true,");
            sb.AppendLine("  \"mutationAuthorized\": false,");
            sb.AppendLine("  \"profitTradingDeprioritized\": true,");
            sb.AppendLine("  \"tradingFocus\": \"food_security_only_no_profit_trade\",");
            JsonNum(sb, "currentSpeed", report.CurrentSpeed, true);
            JsonNum(sb, "baseSpeed", report.BaseSpeed, true);
            JsonNum(sb, "morale", report.Morale, true);
            JsonNum(sb, "estimatedSpeedAfterPlan", report.EstimatedSpeedAfterPlan, true);
            JsonNum(sb, "estimatedSpeedGain", report.EstimatedSpeedGain, true);
            JsonStr(sb, "estimateConfidence", report.EstimateConfidence, true);
            sb.AppendLine($"  \"memberCount\": {report.MemberCount},");
            sb.AppendLine($"  \"healthyCount\": {report.HealthyCount},");
            sb.AppendLine($"  \"woundedCount\": {report.WoundedCount},");
            sb.AppendLine($"  \"mountedMen\": {report.MountedMen},");
            sb.AppendLine($"  \"footmen\": {report.Footmen},");
            sb.AppendLine($"  \"prisonerCount\": {report.PrisonerCount},");
            JsonStr(sb, "currentSettlement", report.CurrentSettlement, true);
            sb.AppendLine($"  \"townTradeAvailable\": {Bool(report.TownTradeAvailable)},");
            JsonStr(sb, "townTradeReason", report.TownTradeReason, true);
            JsonNum(sb, "capacity", report.Capacity, true);
            JsonNum(sb, "totalWeight", report.TotalWeight, true);
            JsonNum(sb, "currentHerdingExcess", report.CurrentHerdingExcess, true);
            JsonNum(sb, "targetAnimals", report.TargetAnimals, true);
            sb.AppendLine($"  \"currentAnimals\": {report.CurrentAnimals},");
            sb.AppendLine($"  \"plannedAnimals\": {report.PlannedAnimals},");
            sb.AppendLine($"  \"plannedHerdingExcess\": {report.PlannedHerdingExcess},");
            JsonNum(sb, "herdingPenaltyNow", report.HerdingPenaltyNow, true);
            JsonNum(sb, "plannedHerdingPenalty", report.PlannedHerdingPenalty, true);
            JsonNum(sb, "cargoPenaltyNow", report.CargoPenaltyNow, true);
            JsonNum(sb, "plannedWeight", report.PlannedWeight, true);
            JsonNum(sb, "plannedCapacity", report.PlannedCapacity, true);
            JsonNum(sb, "plannedFreeCapacity", report.PlannedFreeCapacity, true);
            JsonNum(sb, "plannedBufferPercent", report.PlannedBufferPercent, true);
            JsonNum(sb, "surplusWeight", report.SurplusWeight, true);
            JsonNum(sb, "surplusCargoWeight", report.SurplusCargoWeight, true);
            sb.AppendLine($"  \"surplusBaseValue\": {report.SurplusBaseValue},");
            sb.AppendLine($"  \"surplusAnimalCount\": {report.SurplusAnimalCount},");
            sb.AppendLine($"  \"herdingRecoveryEstimate\": {Num(report.HerdingRecoveryEstimate)},");
            JsonNum(sb, "cargoRecoveryEstimate", report.CargoRecoveryEstimate, true);
            JsonNum(sb, "targetFoodItems", report.TargetFoodItems, true);
            JsonNum(sb, "targetFoodTypes", report.TargetFoodTypes, true);
            sb.AppendLine($"  \"foodReserveItems\": {report.FoodReserveItems},");
            sb.AppendLine($"  \"foodReserveTypes\": {report.FoodReserveTypes},");
            JsonStr(sb, "limitation", report.Limitations, true);

            sb.AppendLine("  \"food\": {");
            JsonStr(sb, "quantityStatus", report.Food?.QuantityStatus, true, "    ");
            JsonStr(sb, "diversityStatus", report.Food?.DiversityStatus, true, "    ");
            JsonStr(sb, "forecastStatus", report.Food?.ForecastStatus, true, "    ");
            sb.AppendLine($"    \"totalFoodItems\": {report.Food?.TotalFoodItems ?? 0},");
            sb.AppendLine($"    \"uniqueFoodTypes\": {report.Food?.UniqueFoodTypes ?? 0},");
            JsonNum(sb, "estimatedDailyFoodDemand", report.Food?.EstimatedDailyFoodDemand ?? 0f, true, "    ");
            JsonNum(sb, "estimatedDaysRemaining", report.Food?.EstimatedDaysRemaining ?? 0f, true, "    ");
            JsonNum(sb, "estimatedDaysUntilFloor", report.Food?.EstimatedDaysUntilFloor ?? 0f, true, "    ");
            sb.AppendLine($"    \"needsFoodProcurement\": {Bool(report.Food?.NeedsFoodProcurement ?? false)},");
            JsonStr(sb, "detail", report.Food?.Detail, false, "    ");
            sb.AppendLine("  },");

            sb.AppendLine("  \"speedLines\": [");
            for (var i = 0; i < report.SpeedLines.Count; i++)
            {
                var line = report.SpeedLines[i];
                sb.Append("    { ");
                sb.Append($"\"label\": \"{Esc(line.Label)}\", \"value\": {Num(line.Value)}");
                sb.AppendLine(i < report.SpeedLines.Count - 1 ? " }," : " }");
            }
            sb.AppendLine("  ],");

            sb.AppendLine("  \"scenarios\": [");
            for (var i = 0; i < report.Scenarios.Count; i++)
            {
                var scenario = report.Scenarios[i];
                sb.AppendLine("    {");
                JsonStr(sb, "name", scenario.Name, true, "      ");
                JsonStr(sb, "description", scenario.Description, true, "      ");
                JsonNum(sb, "currentSpeed", scenario.CurrentSpeed, true, "      ");
                JsonNum(sb, "estimatedSpeed", scenario.EstimatedSpeed, true, "      ");
                JsonNum(sb, "estimatedGain", scenario.EstimatedGain, true, "      ");
                sb.AppendLine($"      \"animals\": {scenario.Animals},");
                sb.AppendLine($"      \"weight\": {Num(scenario.Weight)},");
                JsonNum(sb, "surplusWeightToRemove", scenario.SurplusWeightToRemove, false, "      ");
                sb.AppendLine(i < report.Scenarios.Count - 1 ? "    }," : "    }");
            }
            sb.AppendLine("  ],");

            sb.AppendLine("  \"actions\": [");
            for (var i = 0; i < report.Actions.Count; i++)
            {
                var action = report.Actions[i];
                sb.AppendLine("    {");
                sb.AppendLine($"      \"priority\": {action.Priority},");
                JsonStr(sb, "actionType", action.ActionType, true, "      ");
                JsonStr(sb, "title", action.Title, true, "      ");
                JsonStr(sb, "instruction", action.Instruction, true, "      ");
                JsonStr(sb, "reason", action.Reason, true, "      ");
                sb.AppendLine($"      \"townTradeFirst\": {Bool(action.TownTradeFirst)},");
                sb.AppendLine($"      \"discardFallbackOnly\": {Bool(action.DiscardFallbackOnly)},");
                sb.AppendLine($"      \"targetAnimals\": {action.TargetAnimals},");
                sb.AppendLine($"      \"currentAnimals\": {action.CurrentAnimals},");
                sb.AppendLine($"      \"surplusAnimals\": {action.SurplusAnimals},");
                JsonNum(sb, "estimatedSpeedGain", action.EstimatedSpeedGain, false, "      ");
                sb.AppendLine(i < report.Actions.Count - 1 ? "    }," : "    }");
            }
            sb.AppendLine("  ],");

            sb.AppendLine("  \"disposalItems\": [");
            for (var i = 0; i < report.DisposalItems.Count; i++)
            {
                var row = report.DisposalItems[i];
                sb.AppendLine("    {");
                AppendItemRow(sb, row, "      ", false);
                sb.AppendLine(i < report.DisposalItems.Count - 1 ? "    }," : "    }");
            }
            sb.AppendLine("  ],");

            sb.AppendLine("  \"keepItems\": [");
            for (var i = 0; i < report.KeepItems.Count; i++)
            {
                var row = report.KeepItems[i];
                sb.AppendLine("    {");
                AppendItemRow(sb, row, "      ", true);
                sb.AppendLine(i < report.KeepItems.Count - 1 ? "    }," : "    }");
            }
            sb.AppendLine("  ]");
            sb.AppendLine("}");

            File.WriteAllText(ReportPath, sb.ToString(), Encoding.UTF8);
        }

        private static void AppendItemRow(StringBuilder sb, PartySpeedItemRow row, string indent, bool keepList)
        {
            JsonStr(sb, "stringId", row.StringId, true, indent);
            JsonStr(sb, "name", row.Name, true, indent);
            JsonStr(sb, "category", row.Category, true, indent);
            JsonStr(sb, "itemType", row.ItemType, true, indent);
            JsonStr(sb, "animalClassification", row.AnimalClassification, true, indent);
            sb.AppendLine($"{indent}\"amount\": {row.Amount},");
            sb.AppendLine($"{indent}\"keepQuantity\": {row.KeepQuantity},");
            sb.AppendLine($"{indent}\"surplusQuantity\": {row.SurplusQuantity},");
            sb.AppendLine($"{indent}\"unitWeight\": {Num(row.UnitWeight)},");
            sb.AppendLine($"{indent}\"totalWeight\": {Num(row.TotalWeight)},");
            sb.AppendLine($"{indent}\"surplusWeight\": {Num(row.SurplusWeight)},");
            sb.AppendLine($"{indent}\"unitValue\": {row.UnitValue},");
            sb.AppendLine($"{indent}\"surplusBaseValue\": {row.SurplusBaseValue},");
            sb.AppendLine($"{indent}\"priority\": {row.Priority},");
            sb.AppendLine($"{indent}\"isFood\": {Bool(row.IsFood)},");
            sb.AppendLine($"{indent}\"isAnimal\": {Bool(row.IsAnimal)},");
            sb.AppendLine($"{indent}\"isMountable\": {Bool(row.IsMountable)},");
            sb.AppendLine($"{indent}\"isTradeGood\": {Bool(row.IsTradeGood)},");
            sb.AppendLine($"{indent}\"isProtected\": {Bool(row.IsQuestItem || row.IsUniqueItem || row.NotMerchandise || row.KeepQuantity > 0)},");
            JsonStr(sb, "protectionReason", row.ProtectionReason ?? string.Empty, true, indent);
            JsonStr(sb, "disposition", keepList ? "keep" : row.Disposition, true, indent);
            JsonStr(sb, "townTradeRule", keepList ? "preserve_exact_keep_list" : "town_trade_first_discard_only_unbuyable_remainder", false, indent);
        }

        private static void JsonStr(StringBuilder sb, string key, string value, bool comma, string indent = "  ")
        {
            sb.Append(indent).Append('"').Append(Esc(key)).Append("\": \"")
                .Append(Esc(value ?? string.Empty)).Append('"');
            if (comma) sb.Append(',');
            sb.AppendLine();
        }

        private static void JsonNum(StringBuilder sb, string key, float value, bool comma, string indent = "  ")
        {
            sb.Append(indent).Append('"').Append(Esc(key)).Append("\": ")
                .Append(Num(value));
            if (comma) sb.Append(',');
            sb.AppendLine();
        }

        private static string Num(float value)
        {
            if (float.IsNaN(value) || float.IsInfinity(value))
            {
                return "0";
            }

            return value.ToString("0.##", CultureInfo.InvariantCulture);
        }

        private static string Bool(bool value) => value ? "true" : "false";

        private static string Esc(string value)
        {
            return (value ?? string.Empty)
                .Replace("\\", "\\\\")
                .Replace("\"", "\\\"")
                .Replace("\r", "\\r")
                .Replace("\n", "\\n");
        }
    }

    public sealed class PartySpeedPlanReport
    {
        public string GeneratedUtc { get; set; }
        public string Source { get; set; }
        public string Report { get; set; }
        public string Verdict { get; set; }
        public string NextAction { get; set; }
        public string PolicyMode { get; set; }
        public bool ReadOnly { get; set; }
        public bool MutationAuthorized { get; set; }
        public bool ProfitTradingDeprioritized { get; set; }
        public float CurrentSpeed { get; set; }
        public float BaseSpeed { get; set; }
        public float Morale { get; set; }
        public float EstimatedSpeedAfterPlan { get; set; }
        public float EstimatedSpeedGain { get; set; }
        public string EstimateConfidence { get; set; }
        public int MemberCount { get; set; }
        public int HealthyCount { get; set; }
        public int WoundedCount { get; set; }
        public int MountedMen { get; set; }
        public int Footmen { get; set; }
        public int PrisonerCount { get; set; }
        public string CurrentSettlement { get; set; }
        public bool TownTradeAvailable { get; set; }
        public string TownTradeReason { get; set; }
        public float Capacity { get; set; }
        public float TotalWeight { get; set; }
        public int CurrentAnimals { get; set; }
        public int PlannedAnimals { get; set; }
        public int CurrentHerdingExcess { get; set; }
        public int PlannedHerdingExcess { get; set; }
        public int TargetAnimals { get; set; }
        public float CurrentAnimalWeight { get; set; }
        public float PlanWeightBeforeCapacityRestore { get; set; }
        public float HerdingPenaltyNow { get; set; }
        public float PlannedHerdingPenalty { get; set; }
        public float CargoPenaltyNow { get; set; }
        public float WoundedPenaltyNow { get; set; }
        public float PrisonerPenaltyNow { get; set; }
        public float MoraleLine { get; set; }
        public float PlannedWeight { get; set; }
        public float PlannedCapacity { get; set; }
        public float PlannedFreeCapacity { get; set; }
        public float PlannedBufferPercent { get; set; }
        public float SurplusWeight { get; set; }
        public float SurplusCargoWeight { get; set; }
        public long SurplusBaseValue { get; set; }
        public int SurplusAnimalCount { get; set; }
        public float HerdingRecoveryEstimate { get; set; }
        public float CargoRecoveryEstimate { get; set; }
        public int TargetFoodItems { get; set; }
        public int TargetFoodTypes { get; set; }
        public int FoodReserveItems { get; set; }
        public int FoodReserveTypes { get; set; }
        public string Limitations { get; set; }
        public FoodInventoryStatus Food { get; set; }
        public List<PartySpeedSpeedLine> SpeedLines { get; set; } = new List<PartySpeedSpeedLine>();
        public List<PartySpeedScenario> Scenarios { get; set; } = new List<PartySpeedScenario>();
        public List<PartySpeedAction> Actions { get; set; } = new List<PartySpeedAction>();
        public List<PartySpeedItemRow> DisposalItems { get; set; } = new List<PartySpeedItemRow>();
        public List<PartySpeedItemRow> KeepItems { get; set; } = new List<PartySpeedItemRow>();
        public List<PartySpeedSpeedLine> OtherPenaltyLines { get; set; } = new List<PartySpeedSpeedLine>();

        public float SurplusAnimalWeightEstimate(List<PartySpeedItemRow> rows)
        {
            return rows == null ? 0f : rows.Where(r => r.IsAnimal).Sum(r => r.SurplusWeight);
        }
    }

    public sealed class PartySpeedSpeedLine
    {
        public string Label { get; set; }
        public float Value { get; set; }
    }

    public sealed class PartySpeedScenario
    {
        public string Name { get; set; }
        public string Description { get; set; }
        public float CurrentSpeed { get; set; }
        public float EstimatedSpeed { get; set; }
        public float EstimatedGain { get; set; }
        public int Animals { get; set; }
        public float Weight { get; set; }
        public float SurplusWeightToRemove { get; set; }
    }

    public sealed class PartySpeedAction
    {
        public int Priority { get; set; }
        public string ActionType { get; set; }
        public string Title { get; set; }
        public string Instruction { get; set; }
        public string Reason { get; set; }
        public bool TownTradeFirst { get; set; }
        public bool DiscardFallbackOnly { get; set; }
        public int TargetAnimals { get; set; }
        public int CurrentAnimals { get; set; }
        public int SurplusAnimals { get; set; }
        public float EstimatedSpeedGain { get; set; }
    }

    public sealed class PartySpeedItemRow
    {
        public string StringId { get; set; }
        public string Name { get; set; }
        public string Category { get; set; }
        public string ItemType { get; set; }
        public string AnimalClassification { get; set; }
        public int Amount { get; set; }
        public float UnitWeight { get; set; }
        public float TotalWeight { get; set; }
        public float SurplusWeight { get; set; }
        public int UnitValue { get; set; }
        public long TotalValue { get; set; }
        public long SurplusBaseValue { get; set; }
        public int Priority { get; set; }
        public bool IsFood { get; set; }
        public bool IsAnimal { get; set; }
        public bool IsQuestItem { get; set; }
        public bool IsTradeGood { get; set; }
        public bool IsMountable { get; set; }
        public bool IsUniqueItem { get; set; }
        public bool NotMerchandise { get; set; }
        public float? HorseSpeed { get; set; }
        public int HorseTier { get; set; }
        public float CapacityContribution { get; set; }
        public int KeepQuantity { get; set; }
        public int SurplusQuantity { get; set; }
        public string ProtectionReason { get; set; }
        public string Disposition { get; set; }
    }
}
